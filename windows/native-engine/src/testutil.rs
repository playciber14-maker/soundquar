//! Builders of small fragmented-MP4 files for the tests (the layout follows the live sample of stage E0).

pub fn bx(kind: &[u8; 4], body: &[u8]) -> Vec<u8> {
    let mut v = ((body.len() + 8) as u32).to_be_bytes().to_vec();
    v.extend_from_slice(kind);
    v.extend_from_slice(body);
    v
}

fn cat(parts: &[Vec<u8>]) -> Vec<u8> {
    parts.concat()
}

#[derive(Debug, Clone)]
pub struct InitOpts {
    pub codec: [u8; 4],
    /// Media times of two edit-list entries.
    pub elst: Option<(i64, i64)>,
    pub elst_v1: bool,
    pub mdhd_v1: bool,
    pub trex_dur: u32,
    /// Descriptor lengths in the 4-byte form (0x80 0x80 0x80 n), as the live sample has them.
    pub esds_long_lengths: bool,
}

impl Default for InitOpts {
    fn default() -> Self {
        InitOpts { codec: *b"mp4a", elst: None, elst_v1: false, mdhd_v1: false, trex_dur: 0, esds_long_lengths: false }
    }
}

fn len_bytes(n: usize, long: bool) -> Vec<u8> {
    if long { vec![0x80, 0x80, 0x80, n as u8] } else { vec![n as u8] }
}

pub fn build_init(o: &InitOpts) -> Vec<u8> {
    let asc = [0x12u8, 0x10];
    // esds: ES_Descriptor(03) { ES_ID, flags, DecoderConfigDescriptor(04) { 13 bytes, DecoderSpecificInfo(05) }, SLConfig(06) }
    let dsi = cat(&[vec![0x05], len_bytes(asc.len(), o.esds_long_lengths), asc.to_vec()]);
    let mut dcd_body = vec![0x40, 0x15, 0, 0, 0, 0, 0x02, 0x71, 0, 0, 0x02, 0x71, 0];
    dcd_body.truncate(13);
    dcd_body.extend_from_slice(&dsi);
    let dcd = cat(&[vec![0x04], len_bytes(dcd_body.len(), o.esds_long_lengths), dcd_body]);
    let sl = cat(&[vec![0x06], len_bytes(1, o.esds_long_lengths), vec![0x02]]);
    let mut es_body = vec![0, 1, 0];
    es_body.extend_from_slice(&dcd);
    es_body.extend_from_slice(&sl);
    let es = cat(&[vec![0x03], len_bytes(es_body.len(), o.esds_long_lengths), es_body]);
    let esds = bx(b"esds", &cat(&[vec![0, 0, 0, 0], es]));

    let mut entry_body = vec![0u8; 6];
    entry_body.extend_from_slice(&[0, 1]);                                  // data reference index
    entry_body.extend_from_slice(&[0u8; 8]);
    entry_body.extend_from_slice(&[0, 2, 0, 16, 0, 0, 0, 0]);               // channels, sample size, predefined, reserved
    entry_body.extend_from_slice(&(44100u32 << 16).to_be_bytes());
    entry_body.extend_from_slice(&esds);
    let entry = bx(&o.codec, &entry_body);
    let stsd = bx(b"stsd", &cat(&[vec![0, 0, 0, 0, 0, 0, 0, 1], entry]));
    let stbl = bx(b"stbl", &stsd);
    let minf = bx(b"minf", &cat(&[bx(b"smhd", &[0u8; 8]), stbl]));
    let mdhd = if o.mdhd_v1 {
        let mut b = vec![1, 0, 0, 0];
        b.extend_from_slice(&[0u8; 16]);
        b.extend_from_slice(&44100u32.to_be_bytes());
        b.extend_from_slice(&[0u8; 8 + 4]);
        bx(b"mdhd", &b)
    } else {
        let mut b = vec![0, 0, 0, 0];
        b.extend_from_slice(&[0u8; 8]);
        b.extend_from_slice(&44100u32.to_be_bytes());
        b.extend_from_slice(&[0u8; 4 + 4]);
        bx(b"mdhd", &b)
    };
    let mdia = bx(b"mdia", &cat(&[mdhd, bx(b"hdlr", &[0u8; 37]), minf]));
    let mut trak_parts = vec![bx(b"tkhd", &[0u8; 84])];
    if let Some((a, b)) = o.elst {
        let mut e = vec![if o.elst_v1 { 1 } else { 0 }, 0, 0, 0, 0, 0, 0, 2];
        for mt in [a, b] {
            if o.elst_v1 {
                e.extend_from_slice(&0u64.to_be_bytes());
                e.extend_from_slice(&mt.to_be_bytes());
            } else {
                e.extend_from_slice(&0u32.to_be_bytes());
                e.extend_from_slice(&(mt as i32).to_be_bytes());
            }
            e.extend_from_slice(&[0, 1, 0, 0]);
        }
        trak_parts.push(bx(b"edts", &bx(b"elst", &e)));
    }
    trak_parts.push(mdia);
    let trak = bx(b"trak", &cat(&trak_parts));
    let mut trex = vec![0u8; 24];
    trex[7] = 1;
    trex[12..16].copy_from_slice(&o.trex_dur.to_be_bytes());
    let mvex = bx(b"mvex", &bx(b"trex", &trex));
    let moov = bx(b"moov", &cat(&[bx(b"mvhd", &[0u8; 100]), trak, mvex]));
    cat(&[bx(b"ftyp", b"iso5\0\0\0\0iso5dash"), moov])
}

#[derive(Debug, Clone)]
pub struct SegOpts {
    pub base_time: u64,
    pub sizes: Vec<u32>,
    pub tfdt_v0: bool,
    pub trun_durations: Option<Vec<u32>>,
    pub with_sidx: bool,
    pub with_styp: bool,
    pub base_data_offset: bool,
    /// tfhd carries no default duration (the reader falls back to 1024).
    pub default_in_trex: bool,
}

impl Default for SegOpts {
    fn default() -> Self {
        SegOpts { base_time: 0, sizes: Vec::new(), tfdt_v0: false, trun_durations: None, with_sidx: true, with_styp: true, base_data_offset: false, default_in_trex: false }
    }
}

/// A media segment and the bytes of every frame in it. Frame `i` is `size` bytes of the value `i + 1`.
pub fn build_segment(o: &SegOpts) -> (Vec<u8>, Vec<Vec<u8>>) {
    let payloads: Vec<Vec<u8>> = o.sizes.iter().enumerate().map(|(i, s)| vec![(i + 1) as u8; *s as usize]).collect();
    let mut prefix = Vec::new();
    if o.with_styp {
        prefix.extend_from_slice(&bx(b"styp", b"msdh\0\0\0\0msdhmsix"));
    }
    if o.with_sidx {
        prefix.extend_from_slice(&bx(b"sidx", &[0u8; 44]));
    }
    let moof_for = |data_offset: i32| -> Vec<u8> {
        let mut tfhd = vec![0, 0x02, 0x00, 0x00 | if o.base_data_offset { 0x1 } else { 0 } | if o.default_in_trex { 0 } else { 0x8 }];
        tfhd[1] = 0x02;                                                      // default-base-is-moof
        tfhd.extend_from_slice(&1u32.to_be_bytes());
        if o.base_data_offset { tfhd.extend_from_slice(&0u64.to_be_bytes()); }
        if !o.default_in_trex { tfhd.extend_from_slice(&1024u32.to_be_bytes()); }
        let tfdt = if o.tfdt_v0 {
            let mut b = vec![0, 0, 0, 0];
            b.extend_from_slice(&(o.base_time as u32).to_be_bytes());
            b
        } else {
            let mut b = vec![1, 0, 0, 0];
            b.extend_from_slice(&o.base_time.to_be_bytes());
            b
        };
        let flags: u32 = 0x1 | 0x200 | if o.trun_durations.is_some() { 0x100 } else { 0 };
        let mut trun = flags.to_be_bytes().to_vec();
        trun.extend_from_slice(&(o.sizes.len() as u32).to_be_bytes());
        trun.extend_from_slice(&data_offset.to_be_bytes());
        for (i, s) in o.sizes.iter().enumerate() {
            if let Some(d) = &o.trun_durations { trun.extend_from_slice(&d[i].to_be_bytes()); }
            trun.extend_from_slice(&s.to_be_bytes());
        }
        let traf = bx(b"traf", &cat(&[bx(b"tfhd", &tfhd), bx(b"tfdt", &tfdt), bx(b"trun", &trun)]));
        bx(b"moof", &cat(&[bx(b"mfhd", &[0, 0, 0, 0, 0, 0, 0, 1]), traf]))
    };
    let len = moof_for(0).len() as i32;
    let offset = if o.base_data_offset { prefix.len() as i32 + len + 8 } else { len + 8 };
    let moof = moof_for(offset);
    let mdat = bx(b"mdat", &payloads.concat());
    (cat(&[prefix, moof, mdat]), payloads)
}
