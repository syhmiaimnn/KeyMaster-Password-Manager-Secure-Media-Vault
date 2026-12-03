//! The error codes shared by the Rust code and the C interface.
//!
//! The numbers are part of the C interface (see `ffi.rs`) and of the Dart side
//! (`native_engine.dart`). Never renumber them: add new ones at the end.

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(i32)]
pub enum EngineError {
    /// A pointer was null while its length was not zero.
    NullPointer = -1,
    /// The key is not exactly 32 bytes.
    BadKeyLength = -2,
    /// The output buffer is too small. The needed size is written to `out_len`.
    BufferTooSmall = -3,
    /// The key is wrong, or the data or the associated data was changed.
    AuthenticationFailed = -4,
    /// A number is outside the allowed range (memory, passes, lanes, lengths, salt).
    BadParameters = -5,
    /// The operating system could not give random bytes.
    RandomFailure = -6,
    /// Something that should never happen, including a caught panic.
    Internal = -7,
    /// The sealed data is shorter than a nonce plus a tag.
    InputTooShort = -8,
}

impl EngineError {
    pub const fn code(self) -> i32 {
        self as i32
    }
}

impl core::fmt::Display for EngineError {
    fn fmt(&self, f: &mut core::fmt::Formatter<'_>) -> core::fmt::Result {
        let text = match self {
            EngineError::NullPointer => "null pointer",
            EngineError::BadKeyLength => "the key must be 32 bytes",
            EngineError::BufferTooSmall => "output buffer too small",
            EngineError::AuthenticationFailed => "wrong key or changed data",
            EngineError::BadParameters => "parameter out of range",
            EngineError::RandomFailure => "no random bytes available",
            EngineError::Internal => "internal error",
            EngineError::InputTooShort => "sealed data too short",
        };
        f.write_str(text)
    }
}

impl std::error::Error for EngineError {}
