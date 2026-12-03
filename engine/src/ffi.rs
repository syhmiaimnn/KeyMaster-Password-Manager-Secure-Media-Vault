//! The C interface of the engine, for `dart:ffi`.
//!
//! Rules for every function here:
//! * It returns 0 for success or a negative [`EngineError`] code.
//! * It never panics across the boundary: a panic is caught and returned as
//!   `Internal`.
//! * Input and output buffers belong to the caller. The engine never keeps a
//!   pointer after the call returns.
//! * A pointer may be null only when its length is 0.
//! * Functions that make output write the real size to `*out_len`. If the
//!   buffer is too small they return `BufferTooSmall` and write the size that
//!   is needed, so the caller can ask first and then allocate.

use std::panic::{catch_unwind, AssertUnwindSafe};
use std::slice;

use crate::cipher::{self, OVERHEAD};
use crate::error::EngineError;
use crate::{kdf, random, ABI_VERSION};

/// A read-only buffer from the caller. Null is accepted for an empty buffer.
unsafe fn input<'a>(ptr: *const u8, len: usize) -> Result<&'a [u8], EngineError> {
    if len == 0 {
        return Ok(&[]);
    }
    if ptr.is_null() {
        return Err(EngineError::NullPointer);
    }
    Ok(slice::from_raw_parts(ptr, len))
}

/// A writable buffer from the caller. Null is accepted for an empty buffer.
unsafe fn output<'a>(ptr: *mut u8, cap: usize) -> Result<&'a mut [u8], EngineError> {
    if cap == 0 {
        return Ok(&mut []);
    }
    if ptr.is_null() {
        return Err(EngineError::NullPointer);
    }
    Ok(slice::from_raw_parts_mut(ptr, cap))
}

/// Runs `work`, turning an error or a panic into a return code.
fn guard<F>(work: F) -> i32
where
    F: FnOnce() -> Result<(), EngineError>,
{
    match catch_unwind(AssertUnwindSafe(work)) {
        Ok(Ok(())) => 0,
        Ok(Err(error)) => error.code(),
        Err(_) => EngineError::Internal.code(),
    }
}

/// The version of this interface. Dart checks that it is the one it expects.
#[no_mangle]
pub extern "C" fn km_engine_abi_version() -> u32 {
    ABI_VERSION
}

/// Fills `out[0..out_len]` with random bytes from the operating system.
///
/// # Safety
/// `out` must be valid for writes of `out_len` bytes, or null with `out_len` 0.
#[no_mangle]
pub unsafe extern "C" fn km_random_bytes(out: *mut u8, out_len: usize) -> i32 {
    guard(|| {
        let out = output(out, out_len)?;
        random::fill(out)
    })
}

/// AES-256-GCM encrypt. Writes nonce (12) + ciphertext + tag (16) to `out`,
/// which is `plain_len + 28` bytes.
///
/// # Safety
/// Every pointer must be valid for its length, or null with length 0
/// (`out_len_ptr` must never be null).
#[no_mangle]
pub unsafe extern "C" fn km_aes256gcm_seal(
    key: *const u8,
    key_len: usize,
    aad: *const u8,
    aad_len: usize,
    plain: *const u8,
    plain_len: usize,
    out: *mut u8,
    out_cap: usize,
    out_len_ptr: *mut usize,
) -> i32 {
    guard(|| {
        if out_len_ptr.is_null() {
            return Err(EngineError::NullPointer);
        }
        let key = input(key, key_len)?;
        let aad = input(aad, aad_len)?;
        let plain = input(plain, plain_len)?;

        let needed = plain
            .len()
            .checked_add(OVERHEAD)
            .ok_or(EngineError::BadParameters)?;
        *out_len_ptr = needed;
        if out_cap < needed {
            return Err(EngineError::BufferTooSmall);
        }
        let sealed = cipher::seal(key, aad, plain)?;
        let out = output(out, out_cap)?;
        out[..sealed.len()].copy_from_slice(&sealed);
        *out_len_ptr = sealed.len();
        Ok(())
    })
}

/// AES-256-GCM decrypt of what [`km_aes256gcm_seal`] made. Writes the message
/// to `out`, which is `sealed_len - 28` bytes.
///
/// # Safety
/// Every pointer must be valid for its length, or null with length 0
/// (`out_len_ptr` must never be null).
#[no_mangle]
pub unsafe extern "C" fn km_aes256gcm_open(
    key: *const u8,
    key_len: usize,
    aad: *const u8,
    aad_len: usize,
    sealed: *const u8,
    sealed_len: usize,
    out: *mut u8,
    out_cap: usize,
    out_len_ptr: *mut usize,
) -> i32 {
    guard(|| {
        if out_len_ptr.is_null() {
            return Err(EngineError::NullPointer);
        }
        let key = input(key, key_len)?;
        let aad = input(aad, aad_len)?;
        let sealed = input(sealed, sealed_len)?;

        if sealed.len() < OVERHEAD {
            return Err(EngineError::InputTooShort);
        }
        let needed = sealed.len() - OVERHEAD;
        *out_len_ptr = needed;
        if out_cap < needed {
            return Err(EngineError::BufferTooSmall);
        }
        let plain = cipher::open(key, aad, sealed)?;
        let out = output(out, out_cap)?;
        out[..plain.len()].copy_from_slice(&plain);
        *out_len_ptr = plain.len();
        Ok(())
    })
}

/// Argon2id. Writes exactly `out_len` bytes (16 to 64) to `out`.
///
/// # Safety
/// Every pointer must be valid for its length, or null with length 0.
#[no_mangle]
pub unsafe extern "C" fn km_argon2id(
    password: *const u8,
    password_len: usize,
    salt: *const u8,
    salt_len: usize,
    memory_kib: u32,
    iterations: u32,
    lanes: u32,
    out: *mut u8,
    out_len: usize,
) -> i32 {
    guard(|| {
        let password = input(password, password_len)?;
        let salt = input(salt, salt_len)?;
        let out = output(out, out_len)?;
        kdf::argon2id(password, salt, memory_kib, iterations, lanes, out)
    })
}
