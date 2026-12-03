//! Argon2id (RFC 9106, version 1.3): turns a PIN and a salt into a key.

use argon2::{Algorithm, Argon2, Block, Params, Version};
use zeroize::Zeroizing;

use crate::error::EngineError;

/// Upper limits, so a damaged call cannot make the phone run out of memory.
pub const MAX_MEMORY_KIB: u32 = 262_144; // 256 MiB
pub const MAX_ITERATIONS: u32 = 16;
pub const MAX_LANES: u32 = 8;
pub const MIN_OUTPUT: usize = 16;
pub const MAX_OUTPUT: usize = 64;
pub const MIN_SALT: usize = 8;
pub const MAX_SALT: usize = 1024;

/// Derives `out.len()` bytes into `out`.
///
/// The working memory (about 19 MiB with the KeyMaster settings) is wiped
/// before it is given back, because it was filled from the PIN.
pub fn argon2id(
    password: &[u8],
    salt: &[u8],
    memory_kib: u32,
    iterations: u32,
    lanes: u32,
    out: &mut [u8],
) -> Result<(), EngineError> {
    if out.len() < MIN_OUTPUT
        || out.len() > MAX_OUTPUT
        || salt.len() < MIN_SALT
        || salt.len() > MAX_SALT
        || memory_kib > MAX_MEMORY_KIB
        || iterations == 0
        || iterations > MAX_ITERATIONS
        || lanes == 0
        || lanes > MAX_LANES
    {
        return Err(EngineError::BadParameters);
    }
    let params = Params::new(memory_kib, iterations, lanes, Some(out.len()))
        .map_err(|_| EngineError::BadParameters)?;
    let argon2 = Argon2::new(Algorithm::Argon2id, Version::V0x13, params.clone());
    let mut memory: Zeroizing<Vec<Block>> =
        Zeroizing::new(vec![Block::default(); params.block_count()]);
    argon2
        .hash_password_into_with_memory(password, salt, out, memory.as_mut_slice())
        .map_err(|_| EngineError::BadParameters)
}
