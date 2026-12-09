//! AAC-LC decoding: raw AAC frames in, interleaved f32 samples out (symphonia's decoder; the container is ours).
use crate::asc::{self, Asc};
use crate::error::{EngineError, Result};
use symphonia::core::audio::{Channels, SampleBuffer};
use symphonia::core::codecs::{CodecParameters, Decoder, DecoderOptions, CODEC_TYPE_AAC};
use symphonia::core::formats::Packet;
use symphonia::default::codecs::AacDecoder as Inner;

pub struct AacDecoder {
    inner: Inner,
    asc_bytes: Vec<u8>,
    pub info: Asc,
    buf: Option<SampleBuffer<f32>>,
}

impl AacDecoder {
    /// Only AAC-LC with one or two channels is played; anything else is `Unsupported` (the track goes to the site).
    pub fn new(asc_bytes: &[u8]) -> Result<AacDecoder> {
        let info = asc::parse(asc_bytes)?;
        if info.object_type != 2 {
            return Err(EngineError::Unsupported(format!("AAC object type {} (only AAC-LC is played)", info.object_type)));
        }
        let layout = match info.channels {
            1 => Channels::FRONT_LEFT,
            2 => Channels::FRONT_LEFT | Channels::FRONT_RIGHT,
            n => return Err(EngineError::Unsupported(format!("{n} channels"))),
        };
        let mut p = CodecParameters::new();
        p.for_codec(CODEC_TYPE_AAC).with_sample_rate(info.sample_rate).with_channels(layout).with_extra_data(asc_bytes.to_vec().into_boxed_slice());
        let inner = Inner::try_new(&p, &DecoderOptions::default()).map_err(|e| EngineError::Unsupported(format!("AAC decoder: {e}")))?;
        Ok(AacDecoder { inner, asc_bytes: asc_bytes.to_vec(), info, buf: None })
    }

    /// Forgets the previous frames (after a seek the overlap state of the old position must not leak in).
    pub fn reset(&mut self) -> Result<()> {
        *self = AacDecoder::new(&self.asc_bytes.clone())?;
        Ok(())
    }

    /// Decodes one frame (1024 samples per channel). `ts` is the frame's place in the stream, in samples.
    pub fn decode(&mut self, frame: &[u8], ts: u64) -> Result<&[f32]> {
        let pkt = Packet::new_from_slice(0, ts, 1024, frame);
        let out = self.inner.decode(&pkt).map_err(|e| EngineError::Format(format!("AAC frame: {e}")))?;
        let spec = *out.spec();
        let need = out.capacity() as u64;
        if self.buf.as_ref().map(|b| (b.capacity() as u64) < need * spec.channels.count() as u64).unwrap_or(true) {
            self.buf = Some(SampleBuffer::<f32>::new(need, spec));
        }
        let buf = self.buf.as_mut().expect("just created");
        buf.copy_interleaved_ref(out);
        Ok(buf.samples())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_aac_lc_is_accepted() {
        assert!(AacDecoder::new(&[0x12, 0x10]).is_ok());
        let he = AacDecoder::new(&[0x2B, 0x92, 0x08, 0x00]).err().unwrap();       // object type 5 (HE-AAC)
        assert!(matches!(&he, EngineError::Unsupported(m) if m.contains("object type 5")), "{he:?}");
        assert!(he.is_permanent());
        let six = AacDecoder::new(&[0x11, 0xB0]).err().unwrap();                // 6 channels (5.1)
        assert!(matches!(six, EngineError::Unsupported(_)), "{six:?}");
        assert!(matches!(AacDecoder::new(&[]).err().unwrap(), EngineError::Format(_)));
    }

    #[test]
    fn a_garbage_frame_is_a_format_error_not_a_panic() {
        let mut d = AacDecoder::new(&[0x12, 0x10]).unwrap();
        for junk in [&[][..], &[0u8; 3][..], &[0xFFu8; 40][..]] {
            let _ = d.decode(junk, 0);          // may decode to noise or fail, but must not panic
        }
        assert!(d.reset().is_ok());
    }
}
