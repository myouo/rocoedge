//! 有界的 v3/v4/v5 二进制解码器，对齐归档的 GAFTags 布局。
//!
//! 产出的 JSON 必须与归档的官方 `GAFLoader` 输出一致——差分测试会拿
//! `14.gaf.bin` 跑一遍，逐字段比对 `gaf-model.json`。因此这里的**读取顺序**
//! 是规格的一部分：C# 侧用 `D(("k1",expr1),("k2",expr2))` 建字典，参数从左到右
//! 求值，而 `State()` 之类的函数读取序与字典的书写序并不一致。Rust 侧必须
//! 原样保留那个顺序，否则字节流的偏移会错位。

use std::collections::BTreeMap;
use std::io::{Read, Write};
use std::sync::atomic::{AtomicBool, Ordering};

use serde_json::{Map, Value};

use crate::error::{GafError, GafResult};
use crate::math::{Mat3x2, Vec2, Vec4};
use crate::model::{
  GafAction, GafActionKind, GafAtlas, GafColor, GafElement, GafFilter, GafFilterKind, GafFrame,
  GafModel, GafModelNotice, GafObject, GafObjectKind, GafSequence, GafState, GafTimeline,
};

/// 输入与解压后正文的体积上限，32 MiB。
pub const MAX_BYTES: usize = 32 * 1024 * 1024;
/// 解码后 canonical JSON 的最大字节数。它近似约束节点/字符串放大，不只约束压缩正文。
pub const MAX_MODEL_JSON_BYTES: usize = 64 * 1024 * 1024;

/// 容器魔数（小端 u32），后随 zlib 压缩正文。
/// 前四个字节实际是 `43 41 47 00`，即 "CAG\0"。
const COMPRESSION_CAG: u32 = 4_669_763;

/// 未压缩正文的魔数（小端 u32），前四字节 `46 41 47 00`。
const COMPRESSION_RAW: u32 = 4_669_766;

/// 头部之后到正文之间的固定长度。
const HEADER_BYTES: usize = 10;

/// 解码入口。
pub struct GafBinary;

struct ParsedContainer {
  compression: u32,
  major: u8,
  minor: u8,
  length: u32,
  inflated: Option<Vec<u8>>,
}

impl GafBinary {
  /// Read only global source-atlas metadata. Container size/checksum and tag
  /// bounds remain validated, but this does not certify timeline semantics.
  /// Source lookahead must never expand frame/state JSON or construct a player.
  pub fn atlas_sources(bytes: &[u8]) -> GafResult<Vec<crate::model::GafAtlas>> {
    Self::atlas_sources_direct(bytes, None)
  }

  /// Compressed-source lookahead shares the owning request's cancellation.
  pub fn atlas_sources_cancellable(
    bytes: &[u8],
    cancelled: &AtomicBool,
  ) -> GafResult<Vec<crate::model::GafAtlas>> {
    Self::atlas_sources_direct(bytes, Some(cancelled))
  }

  /// 解码二进制 GAF 并直接建模型。
  pub fn read(bytes: &[u8]) -> GafResult<crate::model::GafModel> {
    Self::read_direct(bytes, None)
  }

  /// 可协作取消的后台解码入口。
  pub fn read_cancellable(
    bytes: &[u8],
    cancelled: &AtomicBool,
  ) -> GafResult<crate::model::GafModel> {
    Self::read_direct(bytes, Some(cancelled))
  }

  /// 解码二进制 GAF，产出与官方加载器同构的 JSON。
  pub fn to_json(bytes: &[u8]) -> GafResult<String> {
    serde_json::to_string(&Self::to_value(bytes, None)?)
      .map_err(|_| GafError::invalid("GAF JSON serialization failed."))
  }

  fn parse_container<'a>(
    bytes: &'a [u8],
    cancelled: Option<&'a AtomicBool>,
  ) -> GafResult<ParsedContainer> {
    check_cancelled(cancelled)?;
    if bytes.len() > MAX_BYTES {
      return Err(GafError::invalid("GAF input exceeds budget."));
    }

    let header_bytes = bytes
      .get(..HEADER_BYTES)
      .ok_or_else(|| GafError::invalid("Truncated GAF."))?;
    let mut header_reader = Reader::new(header_bytes, cancelled);
    let compression = header_reader.u32()?;
    let major = header_reader.u8()?;
    let minor = header_reader.u8()?;
    let length = header_reader.u32()?;

    if !matches!(major, 3..=5) {
      return Err(GafError::invalid("Unsupported GAF version."));
    }
    if u64::from(length) > MAX_BYTES as u64 {
      return Err(GafError::invalid("Declared GAF size exceeds budget."));
    }

    let inflated: Option<Vec<u8>> = match compression {
      COMPRESSION_CAG => Some(inflate_and_verify(bytes, length, cancelled)?),
      COMPRESSION_RAW => {
        let size = bytes.len() as u64;
        if u64::from(length) != size
          && (size < HEADER_BYTES as u64 || u64::from(length) != size - HEADER_BYTES as u64)
        {
          return Err(GafError::invalid("GAF size mismatch."));
        }
        None
      }
      _ => return Err(GafError::invalid("Unknown GAF compression.")),
    };
    Ok(ParsedContainer {
      compression,
      major,
      minor,
      length,
      inflated,
    })
  }

  fn atlas_sources_direct(
    bytes: &[u8],
    cancelled: Option<&AtomicBool>,
  ) -> GafResult<Vec<GafAtlas>> {
    let container = Self::parse_container(bytes, cancelled)?;
    let body = match container.inflated.as_deref() {
      Some(data) => data,
      None => bytes
        .get(HEADER_BYTES..)
        .ok_or_else(|| GafError::invalid("Truncated GAF."))?,
    };
    let mut reader = Reader::new(body, cancelled);
    let scale = if container.major == 3 {
      let _frames_count = reader.u16()?;
      reader.skip_rect()?;
      reader.skip_point()?;
      let mut probe = Reader::slice_of(
        body,
        reader.position(),
        body.len().saturating_sub(reader.position()),
        cancelled,
      );
      probe.scan_legacy_scale(0)?
    } else {
      let scale_count = reader.u32()?;
      reader.check_collection_budget(scale_count)?;
      let mut first_scale: Option<f32> = None;
      for i in 0..scale_count {
        if i & 63 == 0 {
          check_cancelled(cancelled)?;
        }
        let s = reader.f32()?;
        if first_scale.is_none() {
          first_scale = Some(s);
        }
      }
      let csf_count = reader.u32()?;
      reader.check_collection_budget(csf_count)?;
      for i in 0..csf_count {
        if i & 63 == 0 {
          check_cancelled(cancelled)?;
        }
        let _ = reader.f32()?;
      }
      first_scale.ok_or_else(|| GafError::invalid("Invalid atlas scale."))?
    };

    let mut model = GafModel::new_direct(scale)?;
    reader.read_source_tags_direct(0, &mut model)?;
    reader.end()?;
    Ok(model.into_atlases_direct())
  }

  fn read_direct(bytes: &[u8], cancelled: Option<&AtomicBool>) -> GafResult<GafModel> {
    let container = Self::parse_container(bytes, cancelled)?;
    let body = match container.inflated.as_deref() {
      Some(data) => data,
      None => bytes
        .get(HEADER_BYTES..)
        .ok_or_else(|| GafError::invalid("Truncated GAF."))?,
    };
    let mut reader = Reader::new(body, cancelled);

    if container.major == 3 {
      let frames_count = i32::from(reader.u16()?);
      let bounds = reader.rect()?;
      let pivot = reader.point()?;
      let mut probe = Reader::slice_of(
        body,
        reader.position(),
        body.len().saturating_sub(reader.position()),
        cancelled,
      );
      let scale = probe.scan_legacy_scale(0)?;
      let mut model = GafModel::new_direct(scale)?;
      reader.read_timeline_body_direct(
        0,
        Some("root".to_string()),
        frames_count,
        bounds,
        pivot,
        0,
        &mut model,
      )?;
      reader.end()?;
      return model.finish_and_validate();
    }

    let scale_count = reader.u32()?;
    reader.check_collection_budget(scale_count)?;
    let mut first_scale: Option<f32> = None;
    for i in 0..scale_count {
      if i & 63 == 0 {
        check_cancelled(cancelled)?;
      }
      let s = reader.f32()?;
      if first_scale.is_none() {
        first_scale = Some(s);
      }
    }
    let csf_count = reader.u32()?;
    reader.check_collection_budget(csf_count)?;
    for i in 0..csf_count {
      if i & 63 == 0 {
        check_cancelled(cancelled)?;
      }
      let _ = reader.f32()?;
    }
    let scale = first_scale.ok_or_else(|| GafError::invalid("Invalid atlas scale."))?;
    let mut model = GafModel::new_direct(scale)?;
    reader.read_top_level_tags_direct(&mut model)?;
    reader.end()?;
    model.finish_and_validate()
  }

  fn to_value(bytes: &[u8], cancelled: Option<&AtomicBool>) -> GafResult<Value> {
    Self::to_value_selected(bytes, cancelled, false)
  }

  fn to_value_selected(
    bytes: &[u8],
    cancelled: Option<&AtomicBool>,
    sources_only: bool,
  ) -> GafResult<Value> {
    let ParsedContainer {
      compression,
      major,
      minor,
      length,
      inflated,
    } = Self::parse_container(bytes, cancelled)?;

    // 压缩体的正文是解压结果；未压缩体的正文紧跟在 10 字节头之后。
    // 少跳这一步会把头部魔数当成第一个标签去读。
    let body = match inflated.as_deref() {
      Some(data) => data,
      None => bytes
        .get(HEADER_BYTES..)
        .ok_or_else(|| GafError::invalid("Truncated GAF."))?,
    };
    let mut reader = Reader::new(body, cancelled);

    let mut header = Map::new();
    header.insert("compression".to_string(), Value::from(compression));
    header.insert("versionMajor".to_string(), Value::from(major));
    header.insert("versionMinor".to_string(), Value::from(minor));
    header.insert("fileLength".to_string(), Value::from(length));

    if major == 3 {
      header.insert("framesCount".to_string(), Value::from(reader.u16()?));
      header.insert("frameSize".to_string(), reader.rect()?);
      header.insert("pivot".to_string(), reader.point()?);
    } else {
      let scale_count = reader.u32()?;
      let scales = reader.array(scale_count, |r| r.float())?;
      header.insert("scaleValues".to_string(), Value::Array(scales));
      let csf_count = reader.u32()?;
      let csfs = reader.array(csf_count, |r| r.float())?;
      header.insert("csfValues".to_string(), Value::Array(csfs));
    }

    let tags = if sources_only {
      reader.source_tags(0)?
    } else {
      reader.tags(0)?
    };
    reader.end()?;

    let mut root = Map::new();
    root.insert("header".to_string(), Value::Object(header));
    root.insert("tags".to_string(), Value::Array(tags));
    let root = Value::Object(root);
    verify_model_json_budget(&root, cancelled)?;
    Ok(root)
  }
}

struct BudgetWriter<'a> {
  written: usize,
  cancelled: Option<&'a AtomicBool>,
}

impl Write for BudgetWriter<'_> {
  fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
    if self
      .cancelled
      .is_some_and(|cancelled| cancelled.load(Ordering::Relaxed))
    {
      return Err(std::io::Error::other("GAF decoding was cancelled"));
    }
    let next = self.written.saturating_add(bytes.len());
    if next > MAX_MODEL_JSON_BYTES {
      return Err(std::io::Error::other("GAF model JSON exceeds budget"));
    }
    self.written = next;
    Ok(bytes.len())
  }

  fn flush(&mut self) -> std::io::Result<()> {
    Ok(())
  }
}

fn verify_model_json_budget(value: &Value, cancelled: Option<&AtomicBool>) -> GafResult<()> {
  let mut writer = BudgetWriter {
    written: 0,
    cancelled,
  };
  serde_json::to_writer(&mut writer, value)
    .map_err(|_| GafError::invalid("Expanded GAF model exceeds budget."))
}

fn check_cancelled(cancelled: Option<&AtomicBool>) -> GafResult<()> {
  if cancelled.is_some_and(|cancelled| cancelled.load(Ordering::Relaxed)) {
    return Err(GafError::invalid("GAF decoding was cancelled."));
  }
  Ok(())
}

/// 解压 zlib 正文并核验长度与 Adler-32。
fn inflate_and_verify(
  bytes: &[u8],
  length: u32,
  cancelled: Option<&AtomicBool>,
) -> GafResult<Vec<u8>> {
  let payload = bytes
    .get(HEADER_BYTES..)
    .ok_or_else(|| GafError::invalid("Truncated GAF."))?;

  let mut decoder = flate2::read::ZlibDecoder::new(payload);
  let initial_cap = usize::try_from(length)
    .unwrap_or(MAX_BYTES)
    .min(bytes.len().saturating_mul(8))
    .min(MAX_BYTES);
  let mut inflated = Vec::with_capacity(initial_cap);
  let mut buffer = [0_u8; 65536];
  loop {
    check_cancelled(cancelled)?;
    let read = decoder
      .read(&mut buffer)
      .map_err(|_| GafError::invalid("GAF decompression failed."))?;
    if read == 0 {
      break;
    }
    if inflated.len() + read > MAX_BYTES {
      return Err(GafError::invalid("Inflated GAF exceeds budget."));
    }
    let chunk = buffer
      .get(..read)
      .ok_or_else(|| GafError::invalid("GAF decompression failed."))?;
    inflated.extend_from_slice(chunk);
  }

  // 历史上的两种长度约定：算不算那 10 字节前缀。
  if bytes.len() < 16
    || (u64::from(length) != inflated.len() as u64
      && u64::from(length) != inflated.len() as u64 + HEADER_BYTES as u64)
  {
    return Err(GafError::invalid("GAF size mismatch."));
  }

  // Adler-32 存在文件末尾 4 字节，大端。按 NMAX=5552 分块取模，
  // 避免逐字节除法（结果与逐字节取模完全一致，且不溢出 u32）。
  let trailer = bytes
    .get(bytes.len().saturating_sub(4)..)
    .ok_or_else(|| GafError::invalid("GAF checksum mismatch."))?;
  let expected = u32::from_be_bytes(
    trailer
      .try_into()
      .map_err(|_| GafError::invalid("GAF checksum mismatch."))?,
  );
  const MOD_ADLER: u32 = 65521;
  const NMAX: usize = 5552;
  let mut a: u32 = 1;
  let mut b: u32 = 0;
  for chunk in inflated.chunks(NMAX) {
    for &value in chunk {
      a += u32::from(value);
      b += a;
    }
    a %= MOD_ADLER;
    b %= MOD_ADLER;
  }
  if (b << 16 | a) != expected {
    return Err(GafError::invalid("GAF checksum mismatch."));
  }

  Ok(inflated)
}

/// 有界的字节游标。`end` 是绝对位置，切片得到的子游标共用同一片底层字节。
struct Reader<'a> {
  bytes: &'a [u8],
  position: usize,
  end: usize,
  cancelled: Option<&'a AtomicBool>,
}

impl<'a> Reader<'a> {
  /// 覆盖整片字节的游标。
  fn new(bytes: &'a [u8], cancelled: Option<&'a AtomicBool>) -> Self {
    Self {
      bytes,
      position: 0,
      end: bytes.len(),
      cancelled,
    }
  }

  /// 从绝对区间构造子游标。
  fn slice_of(
    bytes: &'a [u8],
    start: usize,
    size: usize,
    cancelled: Option<&'a AtomicBool>,
  ) -> Self {
    Self {
      bytes,
      position: start,
      end: start + size,
      cancelled,
    }
  }

  /// 当前位置。
  fn position(&self) -> usize {
    self.position
  }

  /// 结束位置。
  fn end_position(&self) -> usize {
    self.end
  }

  /// 取走 `n` 字节。
  #[inline]
  fn take(&mut self, n: usize) -> GafResult<&'a [u8]> {
    let remaining = self.end.saturating_sub(self.position);
    if n > remaining {
      return Err(GafError::invalid("Truncated GAF."));
    }
    let start = self.position;
    let slice = self
      .bytes
      .get(start..start + n)
      .ok_or_else(|| GafError::invalid("Truncated GAF."))?;
    self.position = start + n;
    Ok(slice)
  }

  /// 单字节。
  #[inline]
  fn u8(&mut self) -> GafResult<u8> {
    self
      .take(1)?
      .first()
      .copied()
      .ok_or_else(|| GafError::invalid("Truncated GAF."))
  }

  /// 小端 u16。
  #[inline]
  fn u16(&mut self) -> GafResult<u16> {
    let raw: [u8; 2] = self
      .take(2)?
      .try_into()
      .map_err(|_| GafError::invalid("Truncated GAF."))?;
    Ok(u16::from_le_bytes(raw))
  }

  /// 小端 u32。
  #[inline]
  fn u32(&mut self) -> GafResult<u32> {
    let raw: [u8; 4] = self
      .take(4)?
      .try_into()
      .map_err(|_| GafError::invalid("Truncated GAF."))?;
    Ok(u32::from_le_bytes(raw))
  }

  /// 小端 i32。
  #[inline]
  fn i32(&mut self) -> GafResult<i32> {
    let raw: [u8; 4] = self
      .take(4)?
      .try_into()
      .map_err(|_| GafError::invalid("Truncated GAF."))?;
    Ok(i32::from_le_bytes(raw))
  }

  /// 有限浮点（无 Value 装箱）。
  #[inline]
  fn f32(&mut self) -> GafResult<f32> {
    let value = f32::from_bits(self.i32()? as u32);
    if !value.is_finite() {
      return Err(GafError::invalid("Nonfinite GAF value."));
    }
    Ok(value)
  }

  #[inline]
  fn vec2(&mut self) -> GafResult<Vec2> {
    let x = self.f32()?;
    let y = self.f32()?;
    Ok(Vec2::new(x, y))
  }

  fn skip_point(&mut self) -> GafResult<()> {
    let _ = self.f32()?;
    let _ = self.f32()?;
    Ok(())
  }

  fn skip_rect(&mut self) -> GafResult<()> {
    let _ = self.f32()?;
    let _ = self.f32()?;
    let _ = self.f32()?;
    let _ = self.f32()?;
    Ok(())
  }

  fn check_collection_budget(&self, count: u32) -> GafResult<()> {
    let remaining = self.end.saturating_sub(self.position);
    if count > 100_000 || u64::from(count) > remaining as u64 + 1 {
      return Err(GafError::invalid("GAF collection exceeds budget."));
    }
    Ok(())
  }

  /// 有限浮点。
  fn float(&mut self) -> GafResult<Value> {
    Ok(Value::from(self.f32()?))
  }

  /// 只接受 0/1 的布尔。
  fn bool(&mut self) -> GafResult<bool> {
    match self.u8()? {
      0 => Ok(false),
      1 => Ok(true),
      _ => Err(GafError::invalid("Invalid GAF flag.")),
    }
  }

  /// 长度前缀的严格 UTF-8 字符串。
  fn string(&mut self) -> GafResult<String> {
    let length = self.u16()? as usize;
    let raw = self.take(length)?;
    std::str::from_utf8(raw)
      .map(str::to_owned)
      .map_err(|_| GafError::invalid("Invalid UTF-8 in GAF string."))
  }

  /// 点。
  fn point(&mut self) -> GafResult<Value> {
    let x = self.float()?;
    let y = self.float()?;
    Ok(object(vec![("x", x), ("y", y)]))
  }

  /// 矩形。
  fn rect(&mut self) -> GafResult<Value> {
    let x = self.float()?;
    let y = self.float()?;
    let width = self.float()?;
    let height = self.float()?;
    Ok(object(vec![
      ("x", x),
      ("y", y),
      ("width", width),
      ("height", height),
    ]))
  }

  /// 仿射矩阵。
  fn matrix(&mut self) -> GafResult<Value> {
    let a = self.float()?;
    let b = self.float()?;
    let c = self.float()?;
    let d = self.float()?;
    let tx = self.float()?;
    let ty = self.float()?;
    Ok(object(vec![
      ("a", a),
      ("b", b),
      ("c", c),
      ("d", d),
      ("tx", tx),
      ("ty", ty),
    ]))
  }

  /// GAF 颜色，字节序是 b,g,r,a。
  fn color(&mut self) -> GafResult<Value> {
    let b = self.u8()?;
    let g = self.u8()?;
    let r = self.u8()?;
    let a = self.u8()?;
    Ok(object(vec![
      ("b", Value::from(b)),
      ("g", Value::from(g)),
      ("r", Value::from(r)),
      ("a", Value::from(a)),
    ]))
  }

  /// 计数前缀的数组。
  ///
  /// 预算判据照抄 C#：`count > 剩余 + 1`。那个 +1 是原实现的边界余量，
  /// 保留它才能让同一批畸形输入在两边都被拒。
  fn array<F>(&mut self, count: u32, mut item: F) -> GafResult<Vec<Value>>
  where
    F: FnMut(&mut Reader<'a>) -> GafResult<Value>,
  {
    let remaining = self.end.saturating_sub(self.position);
    if count > 100_000 || u64::from(count) > remaining as u64 + 1 {
      return Err(GafError::invalid("GAF collection exceeds budget."));
    }
    let mut result = Vec::with_capacity(count as usize);
    for i in 0..count {
      if i & 63 == 0 {
        check_cancelled(self.cancelled)?;
      }
      result.push(item(self)?);
    }
    Ok(result)
  }

  /// 按长度前缀切出子游标。
  fn slice(&mut self, length: u32) -> GafResult<Reader<'a>> {
    if length > i32::MAX as u32 {
      return Err(GafError::invalid("GAF tag too large."));
    }
    let start = self.position;
    let size = length as usize;
    self.take(size)?;
    Ok(Reader::slice_of(self.bytes, start, size, self.cancelled))
  }

  /// 断言已读到末尾。
  fn end(&self) -> GafResult<()> {
    if self.position != self.end {
      return Err(GafError::invalid("Unexpected trailing GAF data."));
    }
    Ok(())
  }

  /// 标签序列，直到遇到终止标签 0。
  fn source_tags(&mut self, depth: i32) -> GafResult<Vec<Value>> {
    if depth > 32 {
      return Err(GafError::invalid("GAF nesting exceeds budget."));
    }
    let mut sources = Vec::new();
    let mut count = 0_u32;
    loop {
      let id = self.u16()?;
      let length = self.u32()?;
      let mut body = self.slice(length)?;
      if matches!(id, 1 | 8) {
        sources.push(object(vec![
          ("tagId", Value::from(id)),
          ("content", body.atlas_header()?),
        ]));
      } else if id == 13 {
        body.timeline_header()?;
        sources.extend(body.source_tags(depth + 1)?);
        body.end()?;
      } else if id == 0 {
        body.end()?;
        break;
      } else if id > 13 {
        return Err(GafError::invalid(format!("Unsupported GAF tag {id}.")));
      }
      count = count.saturating_add(1);
      if count > 100_000 {
        return Err(GafError::invalid("Too many GAF tags."));
      }
    }
    Ok(sources)
  }

  /// 标签序列，直到遇到终止标签 0。
  fn tags(&mut self, depth: i32) -> GafResult<Vec<Value>> {
    if depth > 32 {
      return Err(GafError::invalid("GAF nesting exceeds budget."));
    }
    let mut tags = Vec::new();
    loop {
      let id = self.u16()?;
      let length = self.u32()?;
      let mut body = self.slice(length)?;
      let content = body.tag(id, depth)?;
      body.end()?;
      tags.push(object(vec![
        ("tagId", Value::from(id)),
        ("content", content),
      ]));
      if id == 0 {
        break;
      }
      if tags.len() > 100_000 {
        return Err(GafError::invalid("Too many GAF tags."));
      }
    }
    Ok(tags)
  }

  /// 单个标签的正文。
  fn tag(&mut self, id: u16, depth: i32) -> GafResult<Value> {
    match id {
      0 => Ok(Value::Null),
      1 | 8 => self.atlas(id == 8),
      2 | 3 | 10 | 11 => {
        let count = self.u32()?;
        let modern = id >= 10;
        self
          .array(count, |r| r.object_entry(modern))
          .map(Value::Array)
      }
      4 | 12 => {
        let count = self.u32()?;
        let modern = id == 12;
        self.array(count, |r| r.frame(modern)).map(Value::Array)
      }
      5 => {
        let count = self.u32()?;
        self
          .array(count, |r| {
            let object_id = r.u32()?;
            let name = r.string()?;
            Ok(object(vec![
              ("objectId", Value::from(object_id)),
              ("name", Value::from(name)),
            ]))
          })
          .map(Value::Array)
      }
      6 => {
        let count = self.u32()?;
        self
          .array(count, |r| {
            let id = r.string()?;
            let start = r.u16()?;
            let end = r.u16()?;
            Ok(object(vec![
              ("id", Value::from(id)),
              ("start", Value::from(start)),
              ("end", Value::from(end)),
            ]))
          })
          .map(Value::Array)
      }
      7 => {
        let count = self.u32()?;
        self.array(count, |r| r.text_field()).map(Value::Array)
      }
      9 => {
        let fps = self.u8()?;
        let color = self.color()?;
        let width = self.u16()?;
        let height = self.u16()?;
        Ok(object(vec![
          ("fps", Value::from(fps)),
          ("color", color),
          ("width", Value::from(width)),
          ("height", Value::from(height)),
        ]))
      }
      13 => self.timeline(depth),
      _ => Err(GafError::invalid(format!("Unsupported GAF tag {id}."))),
    }
  }

  /// 显示对象条目。v4+ 多一个类型字段。
  fn object_entry(&mut self, typed: bool) -> GafResult<Value> {
    let object_id = self.u32()?;
    let reference = self.u32()?;
    let mut entry = Map::new();
    entry.insert("objectId".to_string(), Value::from(object_id));
    entry.insert("elementAtlasIdRef".to_string(), Value::from(reference));
    if typed {
      entry.insert("type".to_string(), Value::from(self.u16()?));
    }
    Ok(Value::Object(entry))
  }

  /// 图集定义。v5 的元素带 scale9 网格。
  fn atlas_header(&mut self) -> GafResult<Value> {
    let scale = self.float()?;

    let atlas_count = self.u8()?;
    let atlases = self.array(u32::from(atlas_count), |r| {
      let id = r.u32()?;
      let source_count = r.u8()?;
      let sources = r.array(u32::from(source_count), |r| {
        let source = r.string()?;
        let csf = r.float()?;
        Ok(object(vec![("source", Value::from(source)), ("csf", csf)]))
      })?;
      Ok(object(vec![
        ("id", Value::from(id)),
        ("sources", Value::Array(sources)),
      ]))
    })?;

    Ok(object(vec![
      ("scale", scale),
      ("atlases", Value::Array(atlases)),
      ("elements", Value::Array(Vec::new())),
    ]))
  }

  fn atlas(&mut self, modern: bool) -> GafResult<Value> {
    let mut content = self.atlas_header()?;
    let element_count = self.u32()?;
    let elements = self.array(element_count, |r| {
      let pivot = r.point()?;
      let origin = r.point()?;
      let scale = r.float()?;
      let size = r.point()?;
      let atlas_id = r.u32()?;
      let element_atlas_id = r.u32()?;
      let mut element = Map::new();
      element.insert("pivot".to_string(), pivot);
      element.insert("origin".to_string(), origin);
      element.insert("scale".to_string(), scale);
      element.insert("size".to_string(), size);
      element.insert("atlasId".to_string(), Value::from(atlas_id));
      element.insert("elementAtlasId".to_string(), Value::from(element_atlas_id));
      if modern {
        let grid = r.bool()?;
        element.insert("hasScale9Grid".to_string(), Value::from(grid));
        element.insert(
          "scale9GridRect".to_string(),
          if grid { r.rect()? } else { Value::Null },
        );
      }
      Ok(Value::Object(element))
    })?;

    content
      .as_object_mut()
      .ok_or_else(|| GafError::invalid("Invalid atlas header."))?
      .insert("elements".into(), Value::Array(elements));
    Ok(content)
  }

  /// 子时间轴。
  fn timeline_header(&mut self) -> GafResult<Vec<(&'static str, Value)>> {
    let id = self.u32()?;
    let frame_count = self.u32()?;
    let bounds = self.rect()?;
    let pivot = self.point()?;
    let has_linkage = self.bool()?;
    let linkage = if has_linkage {
      Value::from(self.string()?)
    } else {
      Value::Null
    };
    Ok(vec![
      ("id", Value::from(id)),
      ("animationFrameCount", Value::from(frame_count)),
      ("boundingBox", bounds),
      ("pivotPoint", pivot),
      ("hasLinkage", Value::from(has_linkage)),
      ("linkageName", linkage),
    ])
  }

  fn timeline(&mut self, depth: i32) -> GafResult<Value> {
    let mut fields = self.timeline_header()?;
    fields.push(("tags", Value::Array(self.tags(depth + 1)?)));
    Ok(object(fields))
  }

  /// 帧记录。v3（tag 4）没有变化位与动作位。
  fn frame(&mut self, modern: bool) -> GafResult<Value> {
    let frame = self.u32()?;
    let changes = if modern { self.bool()? } else { true };
    let actions = if modern { self.bool()? } else { false };

    // 注意求值顺序：state 数组先于 actions 数组被读取。
    let states = if changes {
      let count = self.u32()?;
      Value::Array(self.array(count, |r| r.state())?)
    } else {
      Value::Null
    };
    let action_list = if actions {
      let count = self.u32()?;
      Value::Array(self.array(count, |r| r.action())?)
    } else {
      Value::Null
    };

    Ok(object(vec![
      ("frame", Value::from(frame)),
      ("hasChangesInDisplayList", Value::from(changes)),
      ("hasActions", Value::from(actions)),
      ("state", states),
      ("actions", action_list),
    ]))
  }

  /// 显示状态。
  ///
  /// 读取顺序与字段书写顺序**不同**：三个标志位先读，随后是对象引用、
  /// 深度、透明度、矩阵，最后才是三个按标志位决定是否存在的载荷。
  fn state(&mut self) -> GafResult<Value> {
    let tint = self.bool()?;
    let mask = self.bool()?;
    let effect = self.bool()?;
    let object_ref = self.u32()?;
    let depth = self.i32()?;
    let alpha = self.float()?;
    let matrix = self.matrix()?;

    let mut state = Map::new();
    state.insert("hasColorTransform".to_string(), Value::from(tint));
    state.insert("hasMask".to_string(), Value::from(mask));
    state.insert("hasEffect".to_string(), Value::from(effect));
    state.insert("objectIdRef".to_string(), Value::from(object_ref));
    state.insert("depth".to_string(), Value::from(depth));
    state.insert("alpha".to_string(), alpha);
    state.insert("matrix".to_string(), matrix);

    let color_transform = if tint {
      let alpha_offset = self.float()?;
      let red_multiplier = self.float()?;
      let red_offset = self.float()?;
      let green_multiplier = self.float()?;
      let green_offset = self.float()?;
      let blue_multiplier = self.float()?;
      let blue_offset = self.float()?;
      object(vec![
        ("alphaOffset", alpha_offset),
        ("redMultiplier", red_multiplier),
        ("redOffset", red_offset),
        ("greenMultiplier", green_multiplier),
        ("greenOffset", green_offset),
        ("blueMultiplier", blue_multiplier),
        ("blueOffset", blue_offset),
      ])
    } else {
      Value::Null
    };
    state.insert("colorTransform".to_string(), color_transform);

    let effect_value = if effect {
      let count = self.u8()?;
      Value::Array(self.array(u32::from(count), |r| r.filter())?)
    } else {
      Value::Null
    };
    state.insert("effect".to_string(), effect_value);

    let mask_ref = if mask {
      Value::from(self.u32()?)
    } else {
      Value::Null
    };
    state.insert("maskObjectIdRef".to_string(), mask_ref);

    Ok(Value::Object(state))
  }

  /// 帧动作。
  fn action(&mut self) -> GafResult<Value> {
    let action_type = self.u32()?;
    let scope = self.string()?;
    let length = self.u32()?;
    let mut args = self.slice(length)?;
    let mut params = Vec::new();
    while args.position() < args.end_position() {
      params.push(Value::from(args.string()?));
    }
    Ok(object(vec![
      ("type", Value::from(action_type)),
      ("scope", Value::from(scope)),
      ("params", Value::Array(params)),
    ]))
  }

  /// 滤镜。只有四种官方类型。
  fn filter(&mut self) -> GafResult<Value> {
    let filter_type = self.u32()?;
    let (key, data) = match filter_type {
      0 => {
        let color = self.color()?;
        let blur_x = self.float()?;
        let blur_y = self.float()?;
        let angle = self.float()?;
        let distance = self.float()?;
        let strength = self.float()?;
        let inner = self.bool()?;
        let knockout = self.bool()?;
        (
          "dropShadow",
          object(vec![
            ("color", color),
            ("blurX", blur_x),
            ("blurY", blur_y),
            ("angle", angle),
            ("distance", distance),
            ("strength", strength),
            ("inner", Value::from(inner)),
            ("knockout", Value::from(knockout)),
          ]),
        )
      }
      1 => {
        let blur_x = self.float()?;
        let blur_y = self.float()?;
        ("blur", object(vec![("blurX", blur_x), ("blurY", blur_y)]))
      }
      2 => {
        let color = self.color()?;
        let blur_x = self.float()?;
        let blur_y = self.float()?;
        let strength = self.float()?;
        let inner = self.bool()?;
        let knockout = self.bool()?;
        (
          "glow",
          object(vec![
            ("color", color),
            ("blurX", blur_x),
            ("blurY", blur_y),
            ("strength", strength),
            ("inner", Value::from(inner)),
            ("knockout", Value::from(knockout)),
          ]),
        )
      }
      6 => {
        let mut matrix = Map::new();
        for field in COLOR_MATRIX_FIELDS {
          matrix.insert(field.to_string(), self.float()?);
        }
        ("colorMatrix", Value::Object(matrix))
      }
      _ => return Err(GafError::invalid("Unknown GAF filter.")),
    };

    Ok(object(vec![
      ("type", Value::from(filter_type)),
      (key, data),
    ]))
  }

  /// 文本域定义。
  fn text_field(&mut self) -> GafResult<Value> {
    let mut field = Map::new();

    let id = self.u32()?;
    let pivot = self.point()?;
    let width = self.float()?;
    let height = self.float()?;
    let text = self.string()?;
    let embed_fonts = self.bool()?;
    let multiline = self.bool()?;
    let word_wrap = self.bool()?;
    let has_restrict = self.bool()?;
    let restrict = if has_restrict {
      Value::from(self.string()?)
    } else {
      Value::Null
    };
    let editable = self.bool()?;
    let selectable = self.bool()?;
    let password = self.bool()?;
    let max_chars = self.u32()?;
    let align = self.u32()?;
    let block_indent = self.u32()?;
    let bold = self.bool()?;
    let bullet = self.bool()?;
    let color = self.color()?;
    let font = self.string()?;
    let indent = self.u32()?;
    let italic = self.bool()?;
    let kerning = self.bool()?;
    let leading = self.u32()?;
    let left_margin = self.u32()?;
    let letter_spacing = self.float()?;
    let right_margin = self.u32()?;
    let size = self.u32()?;
    let tab_count = self.u32()?;
    let tab_stops = self.array(tab_count, |r| {
      let value = r.u32()?;
      Ok(object(vec![("value", Value::from(value))]))
    })?;
    let target = self.string()?;
    let underline = self.bool()?;
    let url = self.string()?;

    field.insert("id".to_string(), Value::from(id));
    field.insert("pivot".to_string(), pivot);
    field.insert("width".to_string(), width);
    field.insert("height".to_string(), height);
    field.insert("text".to_string(), Value::from(text));
    field.insert("embedFonts".to_string(), Value::from(embed_fonts));
    field.insert("multiline".to_string(), Value::from(multiline));
    field.insert("wordWrap".to_string(), Value::from(word_wrap));
    field.insert("hasRestrict".to_string(), Value::from(has_restrict));
    field.insert("restrict".to_string(), restrict);
    field.insert("editable".to_string(), Value::from(editable));
    field.insert("selectable".to_string(), Value::from(selectable));
    field.insert("displayAsPassword".to_string(), Value::from(password));
    field.insert("maxChars".to_string(), Value::from(max_chars));
    field.insert("align".to_string(), Value::from(align));
    field.insert("blockIndent".to_string(), Value::from(block_indent));
    field.insert("bold".to_string(), Value::from(bold));
    field.insert("bullet".to_string(), Value::from(bullet));
    field.insert("color".to_string(), color);
    field.insert("font".to_string(), Value::from(font));
    field.insert("indent".to_string(), Value::from(indent));
    field.insert("italic".to_string(), Value::from(italic));
    field.insert("kerning".to_string(), Value::from(kerning));
    field.insert("leading".to_string(), Value::from(leading));
    field.insert("leftMargin".to_string(), Value::from(left_margin));
    field.insert("letterSpacing".to_string(), letter_spacing);
    field.insert("rightMargin".to_string(), Value::from(right_margin));
    field.insert("size".to_string(), Value::from(size));
    field.insert("tabStops".to_string(), Value::Array(tab_stops));
    field.insert("target".to_string(), Value::from(target));
    field.insert("underline".to_string(), Value::from(underline));
    field.insert("url".to_string(), Value::from(url));

    Ok(Value::Object(field))
  }

  /// v3 兼容预扫描：仅读取顶层标签头和图集的 scale 字段，找出最接近 1.0 的缩放。
  fn scan_legacy_scale(&mut self, depth: i32) -> GafResult<f32> {
    if depth > 32 {
      return Err(GafError::invalid("GAF nesting exceeds budget."));
    }
    let mut best: Option<f32> = None;
    let mut count = 0_u32;
    loop {
      check_cancelled(self.cancelled)?;
      let id = self.u16()?;
      let length = self.u32()?;
      let mut body = self.slice(length)?;
      if matches!(id, 1 | 8) {
        let candidate = body.f32()?;
        let replace = match best {
          None => true,
          Some(current) => (candidate - 1.0).abs() < (current - 1.0).abs(),
        };
        if replace {
          best = Some(candidate);
        }
      } else if id == 0 {
        body.end()?;
        break;
      } else if id > 13 {
        return Err(GafError::invalid(format!("Unsupported GAF tag {id}.")));
      }
      count = count.saturating_add(1);
      if count > 100_000 {
        return Err(GafError::invalid("Too many GAF tags."));
      }
    }
    Ok(best.unwrap_or(1.0))
  }

  /// 直接读取源图集元数据（用于 compressed-source lookahead），不构建 JSON DOM。
  fn read_source_tags_direct(&mut self, depth: i32, model: &mut GafModel) -> GafResult<()> {
    if depth > 32 {
      return Err(GafError::invalid("GAF nesting exceeds budget."));
    }
    let mut count = 0_u32;
    loop {
      check_cancelled(self.cancelled)?;
      let id = self.u16()?;
      let length = self.u32()?;
      let mut body = self.slice(length)?;
      if matches!(id, 1 | 8) {
        body.read_atlas_header_direct(model)?;
      } else if id == 13 {
        body.skip_timeline_header()?;
        body.read_source_tags_direct(depth + 1, model)?;
        body.end()?;
      } else if id == 0 {
        body.end()?;
        break;
      } else if id > 13 {
        return Err(GafError::invalid(format!("Unsupported GAF tag {id}.")));
      }
      count = count.saturating_add(1);
      if count > 100_000 {
        return Err(GafError::invalid("Too many GAF tags."));
      }
    }
    Ok(())
  }

  fn skip_timeline_header(&mut self) -> GafResult<()> {
    let _id = self.u32()?;
    let _frame_count = self.u32()?;
    self.skip_rect()?;
    self.skip_point()?;
    let has_linkage = self.bool()?;
    if has_linkage {
      let _ = self.string()?;
    }
    Ok(())
  }

  fn read_top_level_tags_direct(&mut self, model: &mut GafModel) -> GafResult<()> {
    let mut count = 0_u32;
    loop {
      check_cancelled(self.cancelled)?;
      let id = self.u16()?;
      let length = self.u32()?;
      let mut body = self.slice(length)?;
      match id {
        0 => {
          body.end()?;
          break;
        }
        1 | 8 => {
          body.read_atlas_direct(id == 8, model)?;
          body.end()?;
        }
        9 => {
          let fps = body.u8()?;
          let _color = body.take(4)?;
          let _width = body.u16()?;
          let _height = body.u16()?;
          body.end()?;
          model.set_fps_direct(i32::from(fps));
        }
        13 => {
          body.read_timeline_direct(0, model)?;
          body.end()?;
        }
        2..=7 | 10..=12 => {
          return Err(GafError::invalid(format!(
            "Unsupported top-level GAF tag {id}."
          )));
        }
        _ => return Err(GafError::invalid(format!("Unsupported GAF tag {id}."))),
      }
      count = count.saturating_add(1);
      if count > 100_000 {
        return Err(GafError::invalid("Too many GAF tags."));
      }
    }
    Ok(())
  }

  fn read_atlas_header_direct(&mut self, model: &mut GafModel) -> GafResult<bool> {
    let scale = self.f32()?;
    let matched = scale == model.scale();
    let atlas_count = u32::from(self.u8()?);
    self.check_collection_budget(atlas_count)?;
    for _ in 0..atlas_count {
      let id = self.u32()?;
      let source_count = u32::from(self.u8()?);
      self.check_collection_budget(source_count)?;
      let mut sources = if matched {
        Vec::with_capacity(source_count as usize)
      } else {
        Vec::new()
      };
      for _ in 0..source_count {
        let source = self.string()?;
        let csf = self.f32()?;
        if matched {
          sources.push((source, csf));
        }
      }
      if matched {
        model.push_atlas_direct(GafAtlas { id, scale, sources })?;
      }
    }
    Ok(matched)
  }

  fn read_atlas_direct(&mut self, modern: bool, model: &mut GafModel) -> GafResult<()> {
    let matched = self.read_atlas_header_direct(model)?;
    let element_count = self.u32()?;
    self.check_collection_budget(element_count)?;
    for i in 0..element_count {
      if i & 63 == 0 {
        check_cancelled(self.cancelled)?;
      }
      let pivot = self.vec2()?;
      let origin = self.vec2()?;
      let scale = self.f32()?;
      let size = self.vec2()?;
      let atlas_id = self.u32()?;
      let element_atlas_id = self.u32()?;
      let scale9 = if modern {
        let grid = self.bool()?;
        if grid {
          if matched {
            Some(self.rect()?)
          } else {
            self.skip_rect()?;
            None
          }
        } else {
          None
        }
      } else {
        None
      };
      if matched {
        model.insert_element_direct(GafElement {
          id: element_atlas_id,
          atlas: atlas_id,
          scale,
          origin,
          size,
          pivot,
          scale9,
        })?;
      }
    }
    Ok(())
  }

  fn read_timeline_direct(&mut self, depth: i32, model: &mut GafModel) -> GafResult<()> {
    if depth > 32 {
      return Err(GafError::invalid("GAF nesting exceeds budget."));
    }
    let id = self.u32()?;
    let raw_count = self.u32()?;
    let frame_count =
      i32::try_from(raw_count).map_err(|_| GafError::invalid("Invalid timeline length."))?;
    let bounds = self.rect()?;
    let pivot = self.point()?;
    let has_linkage = self.bool()?;
    let name = if has_linkage {
      Some(self.string()?)
    } else {
      None
    };
    self.read_timeline_body_direct(id, name, frame_count, bounds, pivot, depth + 1, model)
  }

  #[allow(clippy::too_many_arguments)]
  fn read_timeline_body_direct(
    &mut self,
    timeline_id: u32,
    name: Option<String>,
    count: i32,
    bounds: Value,
    pivot: Value,
    depth: i32,
    model: &mut GafModel,
  ) -> GafResult<()> {
    if depth > 32 {
      return Err(GafError::invalid("GAF nesting exceeds budget."));
    }
    if !(1..=100_000).contains(&count) {
      return Err(GafError::invalid("Invalid timeline length."));
    }

    let mut objects: BTreeMap<u32, GafObject> = BTreeMap::new();
    let mut names: BTreeMap<String, u32> = BTreeMap::new();
    let mut sequences: BTreeMap<String, GafSequence> = BTreeMap::new();
    let mut frames = vec![GafFrame::empty(); count as usize];
    let mut encoded_extent = 0_i32;
    let mut tag_count = 0_u32;

    loop {
      check_cancelled(self.cancelled)?;
      let kind = self.u16()?;
      let length = self.u32()?;
      let mut body = self.slice(length)?;
      match kind {
        0 => {
          body.end()?;
          break;
        }
        1 | 8 => {
          body.read_atlas_direct(kind == 8, model)?;
          body.end()?;
        }
        2 | 3 | 10 | 11 => {
          let masked = kind == 2 || kind == 11;
          let typed = kind >= 10;
          let obj_count = body.u32()?;
          body.check_collection_budget(obj_count)?;
          for i in 0..obj_count {
            if i & 63 == 0 {
              check_cancelled(self.cancelled)?;
            }
            let id = body.u32()?;
            let reference = body.u32()?;
            let code = if typed { i32::from(body.u16()?) } else { 0 };
            if objects.contains_key(&id) {
              return Err(GafError::invalid("Duplicate GAF object."));
            }
            objects.insert(
              id,
              GafObject {
                id,
                reference,
                kind: GafObjectKind::from_code(code)?,
                mask: masked,
              },
            );
          }
          body.end()?;
        }
        4 | 12 => {
          let modern = kind == 12;
          let record_count = body.u32()?;
          body.check_collection_budget(record_count)?;
          let mut states: BTreeMap<u32, GafState> = BTreeMap::new();
          let model_scale = model.scale();
          for _ in 0..record_count {
            check_cancelled(self.cancelled)?;
            let raw_frame = body.u32()?;
            let frame_num = i32::try_from(raw_frame)
              .map_err(|_| GafError::invalid("Frame outside timeline."))?;
            let index = frame_num - 1;
            if index < 0 || index >= count {
              return Err(GafError::invalid("Frame outside timeline."));
            }
            encoded_extent = encoded_extent.max(index + 1);

            let has_changes = if modern { body.bool()? } else { true };
            let has_actions = if modern { body.bool()? } else { false };

            if has_changes {
              let change_count = body.u32()?;
              body.check_collection_budget(change_count)?;
              for i in 0..change_count {
                if i & 63 == 0 {
                  check_cancelled(self.cancelled)?;
                }
                let parsed = body.read_state_direct(model_scale)?;
                if parsed.alpha == 0.0 {
                  states.remove(&parsed.object);
                } else {
                  states.insert(parsed.object, parsed);
                }
              }
            }

            let mut actions = Vec::new();
            if has_actions {
              let action_count = body.u32()?;
              body.check_collection_budget(action_count)?;
              actions.reserve(action_count as usize);
              for _ in 0..action_count {
                actions.push(body.read_action_direct()?);
              }
            }

            model.charge_state_slots_direct(states.len(), timeline_id)?;
            let slot = frames
              .get_mut(index as usize)
              .ok_or_else(|| GafError::invalid("Frame outside timeline."))?;
            *slot = GafFrame::new(states.values().cloned().collect(), actions);
          }
          body.end()?;
        }
        5 => {
          let entry_count = body.u32()?;
          body.check_collection_budget(entry_count)?;
          for _ in 0..entry_count {
            let replacement = body.u32()?;
            let entry_name = body.string()?;
            if let Some(previous) = names.insert(entry_name.clone(), replacement) {
              model.push_notice_direct(GafModelNotice::ReplacedObjectName {
                timeline: timeline_id,
                name: entry_name,
                previous,
                replacement,
              });
            }
          }
          body.end()?;
        }
        6 => {
          let seq_count = body.u32()?;
          body.check_collection_budget(seq_count)?;
          for _ in 0..seq_count {
            let id = body.string()?;
            let start = i32::from(body.u16()?) - 1;
            let end = i32::from(body.u16()?);
            if start < 0 || end < start || end > count {
              return Err(GafError::invalid(format!(
                "Invalid sequence {id}: start={} end={end} timeline_frames={count}.",
                start + 1
              )));
            }
            if sequences.contains_key(&id) {
              return Err(GafError::invalid("Duplicate GAF sequence."));
            }
            sequences.insert(id, GafSequence { start, end });
          }
          body.end()?;
        }
        7 => {
          let field_count = body.u32()?;
          body.check_collection_budget(field_count)?;
          for _ in 0..field_count {
            let field = body.text_field()?;
            let id = field
              .get("id")
              .and_then(Value::as_u64)
              .and_then(|raw| u32::try_from(raw).ok())
              .ok_or_else(|| GafError::invalid("Expected a GAF integer."))?;
            model.insert_text_field_direct(id, field)?;
          }
          body.end()?;
        }
        9 => {
          let fps = body.u8()?;
          let _color = body.take(4)?;
          let _width = body.u16()?;
          let _height = body.u16()?;
          body.end()?;
          model.set_fps_direct(i32::from(fps));
        }
        13 => {
          body.read_timeline_direct(depth, model)?;
          body.end()?;
        }
        _ => return Err(GafError::invalid(format!("Unsupported GAF tag {kind}."))),
      }
      tag_count = tag_count.saturating_add(1);
      if tag_count > 100_000 {
        return Err(GafError::invalid("Too many GAF tags."));
      }
    }

    model.insert_timeline_direct(GafTimeline {
      id: timeline_id,
      name,
      frame_count: count,
      bounds,
      pivot,
      objects,
      names,
      sequences,
      frames,
      encoded_frame_extent: encoded_extent,
    })
  }

  fn read_state_direct(&mut self, model_scale: f32) -> GafResult<GafState> {
    let tint = self.bool()?;
    let mask = self.bool()?;
    let effect = self.bool()?;
    let object_ref = self.u32()?;
    let depth = self.i32()?;
    let alpha = self.f32()?;
    let a = self.f32()?;
    let b = self.f32()?;
    let c = self.f32()?;
    let d = self.f32()?;
    let tx = self.f32()? * model_scale;
    let ty = self.f32()? * model_scale;

    let color = if tint {
      let alpha_offset = self.f32()?;
      let red_multiplier = self.f32()?;
      let red_offset = self.f32()?;
      let green_multiplier = self.f32()?;
      let green_offset = self.f32()?;
      let blue_multiplier = self.f32()?;
      let blue_offset = self.f32()?;
      GafColor {
        mult: Vec4::new(red_multiplier, green_multiplier, blue_multiplier, alpha),
        offset: Vec4::new(red_offset, green_offset, blue_offset, alpha_offset),
      }
    } else {
      GafColor {
        mult: Vec4::new(1.0, 1.0, 1.0, alpha),
        offset: Vec4::ZERO,
      }
    };

    let filters = if effect {
      let count = u32::from(self.u8()?);
      self.check_collection_budget(count)?;
      let mut list = Vec::with_capacity(count as usize);
      for _ in 0..count {
        list.push(self.read_filter_direct()?);
      }
      list
    } else {
      Vec::new()
    };

    let mask_ref = if mask { Some(self.u32()?) } else { None };

    Ok(GafState {
      object: object_ref,
      depth,
      alpha,
      matrix: Mat3x2::new(a, b, c, d, tx, ty),
      color,
      mask: mask_ref,
      filters,
    })
  }

  fn read_action_direct(&mut self) -> GafResult<GafAction> {
    let raw_type = self.u32()?;
    let code = i32::try_from(raw_type).map_err(|_| GafError::invalid("Unknown frame action."))?;
    let kind = GafActionKind::from_code(code)?;
    let scope = self.string()?;
    let length = self.u32()?;
    let mut args = self.slice(length)?;
    let mut parameters = Vec::new();
    while args.position() < args.end_position() {
      parameters.push(args.string()?);
    }
    Ok(GafAction {
      kind,
      scope,
      parameters,
    })
  }

  fn read_filter_direct(&mut self) -> GafResult<GafFilter> {
    let filter_type = self.u32()?;
    match filter_type {
      0 => {
        let color = self.color()?;
        let blur_x = self.float()?;
        let blur_y = self.float()?;
        let angle = self.float()?;
        let distance = self.float()?;
        let strength = self.float()?;
        let inner = self.bool()?;
        let knockout = self.bool()?;
        Ok(GafFilter::new(
          GafFilterKind::DropShadow,
          object(vec![
            ("color", color),
            ("blurX", blur_x),
            ("blurY", blur_y),
            ("angle", angle),
            ("distance", distance),
            ("strength", strength),
            ("inner", Value::from(inner)),
            ("knockout", Value::from(knockout)),
          ]),
        ))
      }
      1 => {
        let blur_x = self.float()?;
        let blur_y = self.float()?;
        Ok(GafFilter::new(
          GafFilterKind::Blur,
          object(vec![("blurX", blur_x), ("blurY", blur_y)]),
        ))
      }
      2 => {
        let color = self.color()?;
        let blur_x = self.float()?;
        let blur_y = self.float()?;
        let strength = self.float()?;
        let inner = self.bool()?;
        let knockout = self.bool()?;
        Ok(GafFilter::new(
          GafFilterKind::Glow,
          object(vec![
            ("color", color),
            ("blurX", blur_x),
            ("blurY", blur_y),
            ("strength", strength),
            ("inner", Value::from(inner)),
            ("knockout", Value::from(knockout)),
          ]),
        ))
      }
      6 => {
        let mut raw = [0.0_f32; 20];
        let mut matrix = Map::new();
        for (slot, field) in raw.iter_mut().zip(COLOR_MATRIX_FIELDS) {
          let value = self.f32()?;
          *slot = value;
          matrix.insert(field.to_string(), Value::from(value));
        }
        let [rr, gr, br, ar, r, rg, gg, bg, ag, g, rb, gb, bb, ab, b, ra, ga, ba, aa, a] = raw;
        let ordered = [
          rr, gr, br, ar, rg, gg, bg, ag, rb, gb, bb, ab, ra, ga, ba, aa, r, g, b, a,
        ];
        Ok(GafFilter::from_color_matrix(Value::Object(matrix), ordered))
      }
      _ => Err(GafError::invalid("Unknown GAF filter.")),
    }
  }
}

/// 颜色矩阵的 20 个分量，顺序即字节流顺序。
const COLOR_MATRIX_FIELDS: [&str; 20] = [
  "rr", "gr", "br", "ar", "r", "rg", "gg", "bg", "ag", "g", "rb", "gb", "bb", "ab", "b", "ra",
  "ga", "ba", "aa", "a",
];

/// 按给定顺序建 JSON 对象。
fn object(pairs: Vec<(&str, Value)>) -> Value {
  let mut map = Map::new();
  for (key, value) in pairs {
    map.insert(key.to_string(), value);
  }
  Value::Object(map)
}
