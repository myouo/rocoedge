//! Main-thread handle for one resource owner's bounded preparation horizon.
//! The handle owns alias intentions only; the host cache owns every bundle.

use crate::gaf_reservation::{GafReservationError, GafReservationLease};
use godot::{classes::RefCounted, prelude::*};

enum PreparationState {
    Admitted(GafReservationLease),
    Rejected(GafReservationError),
    Released,
}

#[derive(GodotClass)]
#[class(base=RefCounted, no_init)]
pub struct RocoEdgeGafPreparation {
    #[base]
    base: Base<RefCounted>,
    state: PreparationState,
}

impl RocoEdgeGafPreparation {
    pub(crate) fn project(result: Result<GafReservationLease, GafReservationError>) -> Gd<Self> {
        let state = match result {
            Ok(lease) => PreparationState::Admitted(lease),
            Err(error) => PreparationState::Rejected(error),
        };
        Gd::from_init_fn(|base| Self { base, state })
    }

    fn error_status(error: GafReservationError) -> i32 {
        match error {
            GafReservationError::OwnerCapacity | GafReservationError::HorizonCapacity => Self::BUSY,
            GafReservationError::OwnerExpired => Self::EXPIRED,
            GafReservationError::EmptyAlias | GafReservationError::OwnerIdExhausted => {
                Self::INVALID
            }
        }
    }
}

#[godot_api]
impl RocoEdgeGafPreparation {
    #[constant]
    const ADMITTED: i32 = 0;
    #[constant]
    const BUSY: i32 = 1;
    #[constant]
    const EXPIRED: i32 = 2;
    #[constant]
    const INVALID: i32 = 3;

    #[func]
    fn status(&self) -> i32 {
        match &self.state {
            PreparationState::Admitted(lease) => {
                if lease.is_valid() {
                    Self::ADMITTED
                } else {
                    Self::EXPIRED
                }
            }
            PreparationState::Rejected(error) => Self::error_status(*error),
            PreparationState::Released => Self::EXPIRED,
        }
    }

    /// A refused replacement leaves the previous horizon and its owner intact.
    #[func]
    fn replace_horizon(&mut self, aliases: PackedStringArray) -> i32 {
        match &mut self.state {
            PreparationState::Admitted(lease) => {
                let aliases: Vec<String> =
                    aliases.as_slice().iter().map(GString::to_string).collect();
                match lease.replace_horizon(&aliases) {
                    Ok(()) => Self::ADMITTED,
                    Err(error) => Self::error_status(error),
                }
            }
            PreparationState::Rejected(error) => Self::error_status(*error),
            PreparationState::Released => Self::EXPIRED,
        }
    }

    #[func]
    fn release(&mut self) {
        if let PreparationState::Admitted(lease) = &mut self.state {
            lease.release();
        }
        self.state = PreparationState::Released;
    }
}
