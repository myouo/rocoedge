//! GAF 解码与求值的错误类型。
//!
//! C# 侧一律抛 `InvalidDataException`，测试里靠 `Message.Contains("budget")`
//! 这类字符串断言区分失败原因，所以这里保留消息而不是只留枚举判别式。

use std::fmt;

/// GAF 资产非法：截断、越界、超出预算、语义不成立。
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct GafError {
  kind: GafErrorKind,
  message: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GafErrorKind {
  InvalidData,
  ControlAnalysisBudget {
    estimated_instance_steps: u64,
    limit: u64,
  },
}

impl GafError {
  /// 构造一条非法数据错误。
  pub fn invalid(message: impl Into<String>) -> Self {
    Self {
      kind: GafErrorKind::InvalidData,
      message: message.into(),
    }
  }

  pub(crate) fn control_analysis_budget(
    action: &str,
    estimated_instance_steps: u64,
    limit: u64,
  ) -> Self {
    Self { kind: GafErrorKind::ControlAnalysisBudget { estimated_instance_steps, limit }, message: format!("{action}: selector analysis needs {estimated_instance_steps} instance-steps, limit {limit}") }
  }

  pub fn kind(&self) -> GafErrorKind {
    self.kind
  }

  /// 错误消息，对应 C# 侧的 `Exception.Message`。
  pub fn message(&self) -> &str {
    &self.message
  }
}

impl fmt::Display for GafError {
  fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
    formatter.write_str(&self.message)
  }
}

impl std::error::Error for GafError {}

/// 本 crate 的 Result 别名。
pub type GafResult<T> = Result<T, GafError>;
