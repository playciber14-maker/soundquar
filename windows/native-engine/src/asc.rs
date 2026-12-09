//! AudioSpecificConfig (ISO 14496-3): the few bytes in the `esds` box that say which AAC profile, rate and channels a stream has.
use crate::error::{EngineError, Result};

pub const SAMPLE_RATES: [u32; 13] = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350];

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Asc {
    /// 2 = AAC-LC (the only profile we play), 5 = SBR (HE-AAC), 29 = PS (HE-AACv2), ...
    pub object_type: u8,
    pub sample_rate: u32,
    pub channels: u8,
}

struct Bits<'a> { b: &'a [u8], pos: usize }

impl Bits<'_> {
    fn take(&mut self, n: usize) -> Result<u32> {
        let mut v = 0u32;
        for _ in 0..n {
            let byte = self.b.get(self.pos / 8).ok_or_else(|| EngineError::Format("AudioSpecificConfig is too short".into()))?;
            v = (v << 1) | ((byte >> (7 - self.pos % 8)) & 1) as u32;
            self.pos += 1;
        }
        Ok(v)
    }
}

pub fn parse(asc: &[u8]) -> Result<Asc> {
    let mut r = Bits { b: asc, pos: 0 };
    let mut object_type = r.take(5)?;
    if object_type == 31 {
        object_type = 32 + r.take(6)?;
    }
    let index = r.take(4)?;
    let sample_rate = if index == 15 {
        r.take(24)?
    } else {
        *SAMPLE_RATES.get(index as usize).ok_or_else(|| EngineError::Format("bad sample rate index".into()))?
    };
    let channels = r.take(4)? as u8;
    Ok(Asc { object_type: object_type as u8, sample_rate, channels })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_live_config() {
        // 0x12 0x10 from the sample of stage E0: AAC-LC, 44100 Hz, stereo
        assert_eq!(parse(&[0x12, 0x10]).unwrap(), Asc { object_type: 2, sample_rate: 44100, channels: 2 });
    }

    #[test]
    fn other_configs() {
        assert_eq!(parse(&[0x11, 0x88]).unwrap(), Asc { object_type: 2, sample_rate: 48000, channels: 1 });
        // explicit rate (index 15): object 2, rate 0x00AC44 = 44100, channels 2
        let bits: u64 = ((2u64 << 32) | (15u64 << 28) | (44100u64 << 4) | 2) << 3;      // 37 bits, left-aligned in 5 bytes
        let b = bits.to_be_bytes();
        assert_eq!(parse(&b[3..]).unwrap(), Asc { object_type: 2, sample_rate: 44100, channels: 2 });
        // HE-AAC announces object type 5
        assert_eq!(parse(&[0x2B, 0x92, 0x08, 0x00]).unwrap().object_type, 5);
    }

    #[test]
    fn short_or_bad_input() {
        assert!(parse(&[]).is_err());
        assert!(parse(&[0x12]).is_err());
        assert!(parse(&[0x17, 0x10]).is_err());      // sample rate index 14 is reserved
        assert!(parse(&[0x17, 0xA0]).is_err());      // explicit rate (index 15) cut short
    }
}
