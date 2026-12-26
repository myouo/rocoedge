//! Engine-independent decoded pixel buffers handed across worker threads before
//! main-thread GPU upload.

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DecodedPixelFormat {
    Rgba8,
    BptcRgba,
    Astc4x4,
}

impl DecodedPixelFormat {
    pub fn required_gpu_feature(self) -> Option<&'static str> {
        match self {
            Self::Rgba8 => None,
            Self::BptcRgba => Some("bptc"),
            Self::Astc4x4 => Some("astc"),
        }
    }
}

pub struct DecodedImage {
    pub width: i32,
    pub height: i32,
    pub storage_width: i32,
    pub storage_height: i32,
    pub format: DecodedPixelFormat,
    pub pixels: Vec<u8>,
    pub alpha_mask: Option<Vec<u8>>,
}

impl DecodedImage {
    pub fn rgba8(width: i32, height: i32, pixels: Vec<u8>) -> Self {
        Self {
            width,
            height,
            storage_width: width,
            storage_height: height,
            format: DecodedPixelFormat::Rgba8,
            pixels,
            alpha_mask: None,
        }
    }
}
