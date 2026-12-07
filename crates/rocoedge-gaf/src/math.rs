//! 与 `System.Numerics` 逐位对齐的最小线性代数。
//!
//! 不借用 `glam` 一类的通用库：差分测试要和 C# 的 `Matrix3x2` / `Vector4`
//! 比数值，而各家库的约定不同（行向量 vs 列向量、平移量放第三行还是第三列、
//! 乘法序）。这里只实现 GAF 用得到的那几个操作，语义照抄 `System.Numerics`。

/// 二维向量。
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Vec2 {
  /// X 分量。
  pub x: f32,
  /// Y 分量。
  pub y: f32,
}

impl Vec2 {
  /// 构造。
  pub const fn new(x: f32, y: f32) -> Self {
    Self { x, y }
  }

  /// 全零。
  pub const ZERO: Self = Self::new(0.0, 0.0);
}

/// 四维向量，在 GAF 里承载颜色乘数与偏移。
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Vec4 {
  /// X 分量。
  pub x: f32,
  /// Y 分量。
  pub y: f32,
  /// Z 分量。
  pub z: f32,
  /// W 分量。
  pub w: f32,
}

impl Vec4 {
  /// 构造。
  pub const fn new(x: f32, y: f32, z: f32, w: f32) -> Self {
    Self { x, y, z, w }
  }

  /// 四分量都是 `value`。
  pub const fn splat(value: f32) -> Self {
    Self::new(value, value, value, value)
  }

  /// 全一，对应 `Vector4.One`。
  pub const ONE: Self = Self::splat(1.0);
  /// 全零，对应 `Vector4.Zero`。
  pub const ZERO: Self = Self::splat(0.0);

  /// 全部四个分量有限。
  pub fn is_finite(self) -> bool {
    self.x.is_finite() && self.y.is_finite() && self.z.is_finite() && self.w.is_finite()
  }
}

impl std::ops::Mul for Vec4 {
  type Output = Self;

  /// 逐分量相乘，对应 `Vector4.operator*`。
  fn mul(self, other: Self) -> Self {
    Self::new(
      self.x * other.x,
      self.y * other.y,
      self.z * other.z,
      self.w * other.w,
    )
  }
}

impl std::ops::Add for Vec4 {
  type Output = Self;

  /// 逐分量相加，对应 `Vector4.operator+`。
  fn add(self, other: Self) -> Self {
    Self::new(
      self.x + other.x,
      self.y + other.y,
      self.z + other.z,
      self.w + other.w,
    )
  }
}

/// `System.Numerics.Matrix3x2` 的等价物：3 行 2 列，平移量在第三行。
///
/// 采用行向量约定——`v * M`。因此两个矩阵相乘 `A * B` 表示「先按 A 变换，
/// 再按 B 变换」，这正是 `GafInstance::draw` 里 `state.Matrix * transform`
/// 从子到父逐级合成世界变换所依赖的顺序。
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Mat3x2 {
  /// 第一行第一列。
  pub m11: f32,
  /// 第一行第二列。
  pub m12: f32,
  /// 第二行第一列。
  pub m21: f32,
  /// 第二行第二列。
  pub m22: f32,
  /// 第三行第一列（平移 X）。
  pub m31: f32,
  /// 第三行第二列（平移 Y）。
  pub m32: f32,
}

impl Mat3x2 {
  /// 构造。
  pub const fn new(m11: f32, m12: f32, m21: f32, m22: f32, m31: f32, m32: f32) -> Self {
    Self {
      m11,
      m12,
      m21,
      m22,
      m31,
      m32,
    }
  }

  /// 单位阵。
  pub const IDENTITY: Self = Self::new(1.0, 0.0, 0.0, 1.0, 0.0, 0.0);

  /// 各向同性缩放，对应 `Matrix3x2.CreateScale(float)`。
  pub const fn from_scale_uniform(scale: f32) -> Self {
    Self::new(scale, 0.0, 0.0, scale, 0.0, 0.0)
  }

  /// 求逆，对应 `Matrix3x2.Invert`。
  ///
  /// 奇异判定沿用 .NET 的 `MathF.Abs(det) < float.Epsilon`。注意 C# 的
  /// `float.Epsilon` 是**最小次正规数**（1.4e-45），不是机器精度
  /// （Rust 的 `f32::EPSILON` 是 1.19e-7）——用错会让一批近乎奇异但合法的
  /// 矩阵被拒，所以这里显式取次正规最小值。
  pub fn invert(self) -> Option<Self> {
    let det = self.m11 * self.m22 - self.m21 * self.m12;
    if det.abs() < f32::from_bits(1) {
      return None;
    }
    let inv_det = 1.0 / det;
    Some(Self::new(
      self.m22 * inv_det,
      -self.m12 * inv_det,
      -self.m21 * inv_det,
      self.m11 * inv_det,
      (self.m21 * self.m32 - self.m31 * self.m22) * inv_det,
      (self.m31 * self.m12 - self.m11 * self.m32) * inv_det,
    ))
  }

  /// 六个分量全部有限。
  pub fn is_finite(self) -> bool {
    self.m11.is_finite()
      && self.m12.is_finite()
      && self.m21.is_finite()
      && self.m22.is_finite()
      && self.m31.is_finite()
      && self.m32.is_finite()
  }
}

impl std::ops::Mul for Mat3x2 {
  type Output = Self;

  /// 矩阵乘法，对应 `Matrix3x2.operator*`。
  ///
  /// 行向量约定下 `a * b` 表示「先 a 后 b」。`GafInstance` 里从子到父逐级
  /// 合成世界变换正是靠这个顺序，别写成列向量的直觉顺序。
  fn mul(self, other: Self) -> Self {
    Self::new(
      self.m11 * other.m11 + self.m12 * other.m21,
      self.m11 * other.m12 + self.m12 * other.m22,
      self.m21 * other.m11 + self.m22 * other.m21,
      self.m21 * other.m12 + self.m22 * other.m22,
      self.m31 * other.m11 + self.m32 * other.m21 + other.m31,
      self.m31 * other.m12 + self.m32 * other.m22 + other.m32,
    )
  }
}
