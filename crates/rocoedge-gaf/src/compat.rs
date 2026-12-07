//! 源资产里的已知缺陷属于一套显式的比较策略，不属于资产数据或战斗规则。

use crate::error::{GafError, GafResult};

/// 求值策略。
///
/// `OfficialReference` 复刻官方实现的既有行为（含其缺陷），用于和归档的
/// 官方 JS 做差分；`Corrected` 是生产路径，修正了帧地址与实例重置语义。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GafCompatibility {
  /// 生产语义：多位数帧地址完整解析，新动作不继承旧的停止调度。
  Corrected,
  /// 官方参考语义：帧地址只取首位数字，帧地址被夹到序列末尾。
  OfficialReference,
}

/// goto 动作参数的帧地址解码。
pub struct GafFrameAddress;

impl GafFrameAddress {
  /// 按给定策略把 goto 参数解码成 0 基帧号。
  ///
  /// 官方实现只读参数的**第一个数字字符**（多位数被截断成首位），
  /// 生产路径按十进制整体解析。两者都把 1 基地址转成 0 基。
  pub fn decode(value: Option<&str>, compatibility: GafCompatibility) -> GafResult<i32> {
    let value = value.unwrap_or("");
    match compatibility {
      GafCompatibility::OfficialReference => {
        let first = value
          .as_bytes()
          .first()
          .copied()
          .filter(u8::is_ascii_digit)
          .ok_or_else(|| GafError::invalid("Invalid official goto parameter."))?;
        Ok(i32::from(first - b'0') - 1)
      }
      GafCompatibility::Corrected => {
        // 对应 C# 的 NumberStyles.None：只接受纯数字，不接受正负号、
        // 空白或千位分隔符。Rust 的 i32::from_str 会接受 "−1"，必须自己拦。
        if value.is_empty() || !value.bytes().all(|byte| byte.is_ascii_digit()) {
          return Err(GafError::invalid("Invalid GAF frame address."));
        }
        let frame: i32 = value
          .parse()
          .map_err(|_| GafError::invalid("Invalid GAF frame address."))?;
        if frame < 1 {
          return Err(GafError::invalid("Invalid GAF frame address."));
        }
        Ok(frame - 1)
      }
    }
  }
}
