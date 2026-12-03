//! Random bytes from the operating system.

use aes_gcm::aead::rand_core::{OsRng, RngCore};

use crate::error::EngineError;

/// Fills `buf` with cryptographically secure random bytes.
pub fn fill(buf: &mut [u8]) -> Result<(), EngineError> {
    OsRng
        .try_fill_bytes(buf)
        .map_err(|_| EngineError::RandomFailure)
}
