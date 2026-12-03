//! KeyMaster Tier 2: the cryptographic service layer.
//!
//! This library holds the three things the app needs from a cipher engine:
//! AES-256-GCM, Argon2id and secure random bytes. It is written in Rust so that
//! a buffer overflow or a use-after-free, the classic ways a cryptosystem
//! leaks, cannot happen in this layer. Secret buffers are wiped when dropped.
//!
//! The Flutter app calls it through the plain C functions in [`ffi`], using
//! `dart:ffi`. See `client/lib/native_engine.dart`.

pub mod cipher;
pub mod error;
pub mod ffi;
pub mod kdf;
pub mod random;

pub use error::EngineError;

/// Version of the C interface. The Dart side refuses a library with another number.
pub const ABI_VERSION: u32 = 1;
