# Third-party notices (native-engine)

Ideas and the choice of building blocks are taken from **SoundCloud-Desktop** by zxcloli666
(https://github.com/zxcloli666/SoundCloud-Desktop), MIT License, "Copyright (c) 2025" (from its LICENSE file):
the combination rodio + symphonia + cpal, the retry ladder 300 / 800 / 2000 ms, the connect/read timeouts (5 s / 20 s).
No source code of that project is copied here. If code is ever copied, it goes in a separate file with the MIT notice.

Libraries used (licences read from the crates' metadata, `cargo metadata`, stage E1):
- symphonia, symphonia-core, symphonia-codec-aac, symphonia-metadata 0.5.5: MPL-2.0 (used unmodified, as a dependency)
- small helper crates of symphonia (arrayvec, bitflags, bytemuck, cfg-if, lazy_static, log, encoding_rs, simdutf8, ...): MIT and/or Apache-2.0 (encoding_rs also BSD-3-Clause)

Added in stage E2 (Windows target, from `cargo metadata`; 69 packages in all):
- ureq 3.5.2: MIT OR Apache-2.0; rustls 0.23: Apache-2.0 OR ISC OR MIT; rustls-webpki: ISC; ring 0.17: Apache-2.0 AND ISC
- webpki-roots 1.0.12: CDLA-Permissive-2.0 (the list of trusted root certificates)
- cpal 0.18.2: Apache-2.0 (sound output; WASAPI on Windows)
- the rest: MIT / Apache-2.0 / Zlib / BSD-3-Clause / 0BSD families. The only MPL-2.0 crates are the four symphonia ones above.
