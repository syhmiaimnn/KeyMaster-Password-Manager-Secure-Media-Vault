//! AES-256-GCM with the same byte layout the Dart code already uses:
//!
//!   sealed = nonce (12 bytes) + ciphertext + tag (16 bytes)
//!
//! A fresh random nonce is made for every call, inside the engine, so the
//! caller can never reuse one by mistake.

use aes_gcm::aead::{Aead, KeyInit, Payload};
use aes_gcm::{Aes256Gcm, Nonce};
use zeroize::Zeroizing;

use crate::error::EngineError;
use crate::random;

pub const KEY_LEN: usize = 32;
pub const NONCE_LEN: usize = 12;
pub const TAG_LEN: usize = 16;
/// Bytes that sealing adds to the message.
pub const OVERHEAD: usize = NONCE_LEN + TAG_LEN;

/// Encrypts `plain`. `aad` is checked but not encrypted: it ties the data to its purpose.
pub fn seal(key: &[u8], aad: &[u8], plain: &[u8]) -> Result<Vec<u8>, EngineError> {
    let mut nonce = [0u8; NONCE_LEN];
    random::fill(&mut nonce)?;
    seal_with_nonce(key, &nonce, aad, plain)
}

/// Same as [`seal`] with a nonce chosen by the caller.
///
/// Only for the known-answer tests. It is not part of the C interface, because
/// using one nonce twice with one key breaks AES-GCM.
#[doc(hidden)]
pub fn seal_with_nonce(
    key: &[u8],
    nonce: &[u8; NONCE_LEN],
    aad: &[u8],
    plain: &[u8],
) -> Result<Vec<u8>, EngineError> {
    let cipher = Aes256Gcm::new_from_slice(key).map_err(|_| EngineError::BadKeyLength)?;
    let encrypted = cipher
        .encrypt(Nonce::from_slice(nonce), Payload { msg: plain, aad })
        .map_err(|_| EngineError::Internal)?;
    let mut sealed = Vec::with_capacity(NONCE_LEN + encrypted.len());
    sealed.extend_from_slice(nonce);
    sealed.extend_from_slice(&encrypted);
    Ok(sealed)
}

/// Reverses [`seal`]. Fails if the key or `aad` is wrong or one byte was changed.
/// The result is wiped from memory when it is dropped.
pub fn open(key: &[u8], aad: &[u8], sealed: &[u8]) -> Result<Zeroizing<Vec<u8>>, EngineError> {
    if sealed.len() < OVERHEAD {
        return Err(EngineError::InputTooShort);
    }
    let cipher = Aes256Gcm::new_from_slice(key).map_err(|_| EngineError::BadKeyLength)?;
    let (nonce, rest) = sealed.split_at(NONCE_LEN);
    let plain = cipher
        .decrypt(Nonce::from_slice(nonce), Payload { msg: rest, aad })
        .map_err(|_| EngineError::AuthenticationFailed)?;
    Ok(Zeroizing::new(plain))
}
