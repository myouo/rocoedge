//! Host-owned preparation budgets. Output credits are acquired for a whole
//! bounded bundle, never incrementally while another bundle holds half a budget.
//! Reserved scratch is an allocation allowance, not measured RSS.
use crate::media::media_cache::{MediaLease, MediaMemory, PreparationPriority};
use std::io::{self, BufRead, Cursor, Read, Seek, SeekFrom};
use std::sync::{
    atomic::{AtomicBool, AtomicU64, Ordering},
    Arc, Mutex,
};
use tokio::sync::{OwnedSemaphorePermit, Semaphore};

/// Codecs that retain their own internal row loops still observe cancellation
/// on bounded source reads; ordinary PNGs additionally check every output row.
pub(crate) struct CancellableReader<'a> {
    source: Cursor<&'a [u8]>,
    cancelled: &'a AtomicBool,
}
impl<'a> CancellableReader<'a> {
    pub(crate) fn new(bytes: &'a [u8], cancelled: &'a AtomicBool) -> Self {
        Self {
            source: Cursor::new(bytes),
            cancelled,
        }
    }
    fn check(&self) -> io::Result<()> {
        if self.cancelled.load(Ordering::Acquire) {
            Err(io::Error::other("resource codec cancelled"))
        } else {
            Ok(())
        }
    }
}
impl Read for CancellableReader<'_> {
    fn read(&mut self, buffer: &mut [u8]) -> io::Result<usize> {
        self.check()?;
        let length = buffer.len().min(16 * 1024);
        let selected = buffer
            .get_mut(..length)
            .ok_or_else(|| io::Error::other("invalid bounded codec read"))?;
        self.source.read(selected)
    }
}
impl BufRead for CancellableReader<'_> {
    fn fill_buf(&mut self) -> io::Result<&[u8]> {
        self.check()?;
        let buffer = self.source.fill_buf()?;
        buffer
            .get(..buffer.len().min(16 * 1024))
            .ok_or_else(|| io::Error::other("invalid bounded codec buffer"))
    }
    fn consume(&mut self, amount: usize) {
        self.source.consume(amount);
    }
}
impl Seek for CancellableReader<'_> {
    fn seek(&mut self, position: SeekFrom) -> io::Result<u64> {
        self.check()?;
        self.source.seek(position)
    }
}

const UNIT: u64 = 1024;
/// Whole-bundle output admission budget across in-flight preparations.
/// Desktop uses 4 Bpp RGBA8 (512 MiB pre-slice / up to 665.6 MiB post-slice at
/// the 1.3× slicing guard), while mobile uses 2 Bpp RGBA4444 (256 MiB / 332.8 MiB).
/// Optional capacity stays at exactly 50% of total output capacity so optional
/// warming always leaves headroom for required work.
#[cfg(any(target_os = "android", target_os = "ios"))]
pub(crate) const OUTPUT_BYTES: u64 = 384 << 20;
#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub(crate) const OUTPUT_BYTES: u64 = 1360 << 20;
#[cfg(any(target_os = "android", target_os = "ios"))]
pub(crate) const OPTIONAL_OUTPUT_BYTES: u64 = 192 << 20;
#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub(crate) const OPTIONAL_OUTPUT_BYTES: u64 = 680 << 20;
#[cfg(any(target_os = "android", target_os = "ios"))]
const SCRATCH_BYTES: u64 = 128 << 20;
#[cfg(not(any(target_os = "android", target_os = "ios")))]
const SCRATCH_BYTES: u64 = 256 << 20;

#[derive(Debug, Clone, Copy)]
pub(crate) enum PreparationStage {
    Output,
    OptionalOutput,
    Scratch,
    Cpu,
}
#[derive(Debug)]
pub(crate) enum PreparationError {
    ReservationTooLarge {
        stage: PreparationStage,
        requested: u64,
        limit: u64,
    },
    UnitsOverflow {
        stage: PreparationStage,
        bytes: u64,
    },
    Closed {
        stage: PreparationStage,
    },
    Cancelled,
    ChargeAfterDelivery,
    RepeatedDelivery,
}
impl std::fmt::Display for PreparationError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::ReservationTooLarge {
                stage,
                requested,
                limit,
            } => write!(
                f,
                "{stage:?} preparation reservation {requested} exceeds {limit} bytes"
            ),
            Self::UnitsOverflow { stage, bytes } => write!(
                f,
                "{stage:?} preparation reservation {bytes} bytes exceeds addressable credit units"
            ),
            Self::Closed { stage } => write!(f, "{stage:?} preparation admission closed"),
            Self::Cancelled => f.write_str("resource preparation cancelled"),
            Self::ChargeAfterDelivery => f.write_str("cannot charge a delivered preparation"),
            Self::RepeatedDelivery => f.write_str("preparation accounting was already delivered"),
        }
    }
}
impl std::error::Error for PreparationError {}

pub(crate) struct PreparationBudget {
    output: Arc<Semaphore>,
    optional: Arc<Semaphore>,
    scratch: Arc<Semaphore>,
    cpu: Arc<Semaphore>,
    output_limit: u64,
    optional_limit: u64,
    scratch_limit: u64,
    pub(crate) reserved_output: Arc<AtomicU64>,
    pub(crate) reserved_scratch: Arc<AtomicU64>,
    pub(crate) enable_streaming: bool,
}
impl PreparationBudget {
    pub(crate) fn new(workers: usize) -> Arc<Self> {
        Self::build(workers, false)
    }

    fn build(workers: usize, enable_streaming: bool) -> Arc<Self> {
        let tier = crate::media::device_tier::current_device_tier();
        let output_limit =
            crate::media::device_tier::preparation_output_bytes(tier, OUTPUT_BYTES);
        let optional_limit = crate::media::device_tier::preparation_optional_output_bytes(
            tier,
            OPTIONAL_OUTPUT_BYTES,
        );
        let scratch_limit =
            crate::media::device_tier::preparation_scratch_bytes(tier, SCRATCH_BYTES);
        let cpu_permits = crate::media::device_tier::preparation_cpu_permits(tier, workers);
        Arc::new(Self {
            output: Arc::new(Semaphore::new((output_limit / UNIT) as usize)),
            optional: Arc::new(Semaphore::new((optional_limit / UNIT) as usize)),
            scratch: Arc::new(Semaphore::new((scratch_limit / UNIT) as usize)),
            // Keep an async worker available for IO and cancellation. On mobile
            // UMA devices, cap parallel PNG/LZ4 decodes at 2 (or 1 on low-RAM
            // devices) to prevent multi-way RSS spikes from triggering Android LMK kills.
            cpu: Arc::new(Semaphore::new(cpu_permits)),
            output_limit,
            optional_limit,
            scratch_limit,
            reserved_output: Arc::default(),
            reserved_scratch: Arc::default(),
            enable_streaming,
        })
    }
    async fn acquire(
        pool: &Arc<Semaphore>,
        bytes: u64,
        maximum: u64,
        stage: PreparationStage,
    ) -> Result<OwnedSemaphorePermit, PreparationError> {
        if bytes > maximum {
            return Err(PreparationError::ReservationTooLarge {
                stage,
                requested: bytes,
                limit: maximum,
            });
        }
        let units = u32::try_from(bytes.div_ceil(UNIT))
            .map_err(|_| PreparationError::UnitsOverflow { stage, bytes })?;
        Arc::clone(pool)
            .acquire_many_owned(units)
            .await
            .map_err(|_| PreparationError::Closed { stage })
    }
    pub(crate) async fn output(
        &self,
        bytes: u64,
        priority: PreparationPriority,
    ) -> Result<Reservation, PreparationError> {
        let optional = if priority == PreparationPriority::Optional {
            Some(
                Self::acquire(
                    &self.optional,
                    bytes,
                    self.optional_limit,
                    PreparationStage::OptionalOutput,
                )
                .await?,
            )
        } else {
            None
        };
        let permit = Self::acquire(
            &self.output,
            bytes,
            self.output_limit,
            PreparationStage::Output,
        )
        .await?;
        Ok(Reservation::new(
            permit,
            optional,
            Arc::clone(&self.reserved_output),
            bytes,
        ))
    }
    pub(crate) async fn scratch(&self, bytes: u64) -> Result<Reservation, PreparationError> {
        let permit = Self::acquire(
            &self.scratch,
            bytes,
            self.scratch_limit,
            PreparationStage::Scratch,
        )
        .await?;
        Ok(Reservation::new(
            permit,
            None,
            Arc::clone(&self.reserved_scratch),
            bytes,
        ))
    }
    pub(crate) async fn cpu(&self) -> Result<OwnedSemaphorePermit, PreparationError> {
        Arc::clone(&self.cpu)
            .acquire_owned()
            .await
            .map_err(|_| PreparationError::Closed {
                stage: PreparationStage::Cpu,
            })
    }
}

pub(crate) struct Reservation {
    _permit: OwnedSemaphorePermit,
    _optional: Option<OwnedSemaphorePermit>,
    counter: Arc<AtomicU64>,
    bytes: u64,
}
impl Reservation {
    fn new(
        permit: OwnedSemaphorePermit,
        optional: Option<OwnedSemaphorePermit>,
        counter: Arc<AtomicU64>,
        bytes: u64,
    ) -> Self {
        counter.fetch_add(bytes, Ordering::Relaxed);
        Self {
            _permit: permit,
            _optional: optional,
            counter,
            bytes,
        }
    }
}
impl Drop for Reservation {
    fn drop(&mut self) {
        self.counter.fetch_sub(self.bytes, Ordering::Relaxed);
    }
}

/// Cancellation is also visible inside synchronous codec loops. Aborting the
/// async task alone cannot interrupt a poll that is currently decoding pixels.
pub(crate) struct AssetTask {
    abort: tokio::task::AbortHandle,
    cancelled: Arc<AtomicBool>,
}
impl AssetTask {
    pub(crate) fn new(abort: tokio::task::AbortHandle, cancelled: Arc<AtomicBool>) -> Self {
        Self { abort, cancelled }
    }
    pub(crate) fn abort(&self) {
        self.cancelled.store(true, Ordering::Release);
        self.abort.abort();
    }
}

pub(crate) struct PreparationContext {
    pub(crate) budget: Arc<PreparationBudget>,
    pub(crate) priority: PreparationPriority,
    pub(crate) cancelled: Arc<AtomicBool>,
    lease: Mutex<Accounting>,
    #[cfg(test)]
    pub(crate) rows: AtomicU64,
    #[cfg(test)]
    pub(crate) cancel_after_rows: AtomicU64,
    #[cfg(test)]
    pub(crate) charged: tokio::sync::Notify,
}
enum Accounting {
    Preparing(MediaLease),
    Delivered,
}
impl PreparationContext {
    pub(crate) fn new(
        budget: Arc<PreparationBudget>,
        priority: PreparationPriority,
        memory: Arc<MediaMemory>,
        cancelled: Arc<AtomicBool>,
    ) -> Arc<Self> {
        Arc::new(Self {
            budget,
            priority,
            cancelled,
            lease: Mutex::new(Accounting::Preparing(memory.charge(0))),
            #[cfg(test)]
            rows: AtomicU64::new(0),
            #[cfg(test)]
            cancel_after_rows: AtomicU64::new(0),
            #[cfg(test)]
            charged: tokio::sync::Notify::new(),
        })
    }
    #[cfg(test)]
    pub(crate) fn isolated() -> Arc<Self> {
        Self::new(
            PreparationBudget::new(2),
            PreparationPriority::Required,
            Arc::default(),
            Arc::default(),
        )
    }
    pub(crate) fn check(&self) -> Result<(), PreparationError> {
        if self.cancelled.load(Ordering::Acquire) {
            Err(PreparationError::Cancelled)
        } else {
            Ok(())
        }
    }
    pub(crate) fn check_row(&self) -> Result<(), PreparationError> {
        #[cfg(test)]
        {
            let rows = self.rows.fetch_add(1, Ordering::Relaxed) + 1;
            let stop = self.cancel_after_rows.load(Ordering::Relaxed);
            if stop > 0 && rows >= stop {
                self.cancelled.store(true, Ordering::Release);
            }
        }
        self.check()
    }
    pub(crate) fn charge(&self, bytes: u64) -> Result<(), PreparationError> {
        self.check()?;
        let mut state = self.lease.lock().unwrap_or_else(|error| error.into_inner());
        match &mut *state {
            Accounting::Preparing(lease) => lease.grow(bytes),
            Accounting::Delivered => return Err(PreparationError::ChargeAfterDelivery),
        }
        #[cfg(test)]
        self.charged.notify_one();
        Ok(())
    }
    pub(crate) fn set_charge(&self, bytes: u64) -> Result<(), PreparationError> {
        self.check()?;
        let mut state = self.lease.lock().unwrap_or_else(|error| error.into_inner());
        match &mut *state {
            Accounting::Preparing(lease) => lease.set_bytes(bytes),
            Accounting::Delivered => return Err(PreparationError::ChargeAfterDelivery),
        }
        Ok(())
    }
    pub(crate) fn into_lease(self: Arc<Self>) -> Result<MediaLease, PreparationError> {
        let mut state = self.lease.lock().unwrap_or_else(|error| error.into_inner());
        match std::mem::replace(&mut *state, Accounting::Delivered) {
            Accounting::Preparing(lease) => Ok(lease),
            Accounting::Delivered => Err(PreparationError::RepeatedDelivery),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::future::Future;

    #[tokio::test]
    async fn abort_signals_the_codec_before_joining_the_owned_async_task() {
        let flag = Arc::new(AtomicBool::new(false));
        let task = tokio::spawn(std::future::pending::<()>());
        let owner = AssetTask::new(task.abort_handle(), Arc::clone(&flag));
        owner.abort();
        assert!(flag.load(Ordering::Acquire));
        assert!(task.await.unwrap_err().is_cancelled());
        let mut reader = CancellableReader::new(&[1, 2, 3], &flag);
        assert!(reader.read(&mut [0; 1]).is_err());
    }

    #[tokio::test]
    async fn optional_reserves_required_capacity_and_cancellation_releases_all_credits() {
        let budget = PreparationBudget::new(2);
        let optional = budget
            .output(OPTIONAL_OUTPUT_BYTES, PreparationPriority::Optional)
            .await
            .unwrap();
        let mut waiting = Box::pin(budget.output(1 << 20, PreparationPriority::Optional));
        std::future::poll_fn(|cx| {
            assert!(waiting.as_mut().poll(cx).is_pending());
            std::task::Poll::Ready(())
        })
        .await;
        let required_share = OUTPUT_BYTES - OPTIONAL_OUTPUT_BYTES;
        let required = budget
            .output(required_share, PreparationPriority::Required)
            .await
            .unwrap();
        assert_eq!(budget.reserved_output.load(Ordering::Relaxed), OUTPUT_BYTES);
        drop(waiting);
        drop(optional);
        drop(required);
        assert_eq!(budget.reserved_output.load(Ordering::Relaxed), 0);
        let restored = budget
            .output(OUTPUT_BYTES, PreparationPriority::Required)
            .await
            .unwrap();
        drop(restored);
        assert!(budget
            .output(
                OPTIONAL_OUTPUT_BYTES + (1 << 20),
                PreparationPriority::Optional
            )
            .await
            .is_err());
    }

    #[tokio::test]
    async fn scratch_cpu_and_actual_output_accounting_have_distinct_release_points() {
        let budget = PreparationBudget::new(2);
        let memory = Arc::new(MediaMemory::default());
        let context = PreparationContext::new(
            Arc::clone(&budget),
            PreparationPriority::Required,
            Arc::clone(&memory),
            Arc::default(),
        );
        let scratch = budget.scratch(256 << 20).await.unwrap();
        let cpu = budget.cpu().await.unwrap();
        let mut queued_cpu = Box::pin(budget.cpu());
        std::future::poll_fn(|cx| {
            assert!(queued_cpu.as_mut().poll(cx).is_pending());
            std::task::Poll::Ready(())
        })
        .await;
        context.charge(1024).unwrap();
        assert_eq!(memory.used(), 1024);
        drop(cpu);
        drop(queued_cpu.await.unwrap());
        drop(scratch);
        assert_eq!(budget.reserved_scratch.load(Ordering::Relaxed), 0);
        let delivery = context.into_lease().unwrap();
        assert_eq!(memory.used(), 1024);
        drop(delivery);
        assert_eq!(memory.used(), 0);
    }

    #[test]
    fn delivery_transfers_the_charge_while_admission_metadata_can_still_be_borrowed() {
        let memory = Arc::new(MediaMemory::default());
        let context = PreparationContext::new(
            PreparationBudget::new(2),
            PreparationPriority::Required,
            Arc::clone(&memory),
            Arc::default(),
        );
        let admission = Arc::clone(&context);
        context.charge(32).unwrap();
        let delivery = context.into_lease().unwrap();
        assert_eq!(memory.used(), 32);
        assert!(admission.charge(1).is_err());
        assert!(admission.into_lease().is_err());
        drop(delivery);
        assert_eq!(memory.used(), 0);
    }
}
