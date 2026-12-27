//! SoundQuar for Windows: own playback engine.
//!
//! Stage E2: the pipeline (download, decode, sound output) on top of the E1 logic.
//! - `hls`: playlist parser (media and master), segment timeline;
//! - `demux`: fragmented MP4 (init segment and media segments) → raw AAC frames;
//! - `asc`, `decode`: AudioSpecificConfig and the AAC-LC decoder (symphonia's decoder, our own container code);
//! - `retry`: the retry ladder and the timeouts, ported from the Mac player (`RetryPolicy`);
//! - `error`: one error type with the "retrying cannot help" rule.

pub mod asc;
pub mod decode;
pub mod demux;
pub mod duo;
pub mod engine;
pub mod eq;
pub mod error;
pub mod fetch;
pub mod hls;
pub mod resample;
pub mod retry;
pub mod sink;

#[cfg(test)]
pub(crate) mod testutil;
