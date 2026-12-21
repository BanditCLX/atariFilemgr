# Third-Party Notices

`rg-pack` is dual-licensed under `MIT OR Apache-2.0` (`Copyright (c) 1997-2026 Reservoir Gods`; see `LICENSE-MIT` and `LICENSE-APACHE`). This file documents third-party libraries, algorithms, and 68000 assembly routines included in or distributed with `rg-pack`.

## Statically Linked C Libraries

- **XZ Utils (`liblzma`)** — Public Domain (0BSD / XZ Utils). Statically linked via `liblzma` / `liblzma-sys` for 7z / LZMA2 archive support.

## Rust Crate Dependencies

`rg-pack` and `rg-pack-core` statically link open-source Rust crates from crates.io, including:
- `option-ext` (`MPL-2.0`, via `dirs` / `dirs-sys`; source available at <https://github.com/soc/directories-rs> / <https://crates.io/crates/option-ext>).
- `clap`, `anstream`, `anyhow`, `thiserror`, `serde`, `serde_json`, `toml`, `chrono`, `time`, `sha2`, `getrandom`, `liblzma`, `tempfile`, `libc`, `rustix`, `rustc-hash`, `indexmap`, `fastrand`, `spin`, `digest`, `dirs`, `memchr`, `linux-raw-sys` (`MIT`, `Apache-2.0`, `MIT OR Apache-2.0`, `Unlicense OR MIT`, `Apache-2.0 WITH LLVM-exception`, or `Unicode-3.0`).

## 68000 Assembly Depackers & Encryption Algorithms

- **Reservoir Gods clean-room 68000 depackers** (`RG_SIZE`, `RG_SPEED`, `RG_CRYPT`, `GODPACK`, `RNC`, `COPYLOCK`, `PUCRUNCH`, `CRANKER`, and clean-room decoders under `emit-source`): released under `CC0-1.0` (Public Domain).
- **L-Packer (`LPACKER`)**: embeds Keir Fraser's 68000 inflate routine (`Unlicense` / Public Domain), adapted with Arnaud Carré (Leonard/Oxygene).
- **Modern demoscene / open-source codecs**:
  - **ZX0 / ZX7**: Einar Saukas (`BSD-3-Clause`); original ZX0 68000 raw decoder adapted from Emmanuel Marty (`Zlib`, notice retained in source)
  - **LZ4 / LZSA**: Yann Collet / Emmanuel Marty (`BSD-2-Clause` / `Zlib`); LZSA 68000 framed-stream decoder adapted from Steven Tattersall (`MIT`, notice retained in source)
  - **aPLib / BriefLZ**: Jørgen Ibsen (`Zlib`)
  - **Cranker**: Timm "Bifat" Müller (TEK) & Alain Brobecker (LZO1X adaptation; clean-room `CC0-1.0` 68000 depacker)
  - **Shrinkler**: Aske Simon Christensen (Blueberry / Loonies, `Zlib`: provided 'as-is' without express or implied warranty; permission granted to anyone to use, alter, and redistribute freely, subject to preserving the origin/alteration notice and not misrepresenting authorship)
  - **UPKR**: Dennis Ranke (`exoticorn`, `MIT` / `Unlicense`)
  - **Exomizer**: Magnus Lind (`Zlib`)
  - **PUcrunch**: Pasi Ojala (`BSD` / `LGPL` original; clean-room `CC0-1.0` 68000 depacker shipped under `emit-source`)
  - **Doynamite**: Johan "Doynax" Forslöf (`MIT` / `Unlicense`)
  - **ACRUNCHY**: Aquarium (`2015`, clean-room `CC0-1.0` 68000 depacker)
  - **ST1**: Rapido / Odipar (historical format; clean-room `CC0-1.0` 68000 depacker)
  - **MAAT**: Robbert van Dalen (`odipar` / Rapido / Synergy, `BSD-3-Clause` compressor + free-use-with-attribution 68000 decompressors, `https://github.com/odipar/MAAT`)
  - **TSCC LZ77 / LZ78**: `ray` / `.tSCc.` (historical format; clean-room `CC0-1.0` 68000 depacker)
  - **UPX / NRV**: Markus Oberhumer, László Molnár, John F. Reiser (clean-room 68000 depackers matching NRV2B/2D/2E and UPX formats)
  - **RG-CRYPT (`RG-ChaCha` + Chaskey-12)**: based on ChaCha by Daniel J. Bernstein and Chaskey-12 by Nicky Mouha, Bart Mennink, Anthony Van Herrewege, Dai Watanabe, Bart Preneel, and Ingrid Verbauwhede.
- **Historical Atari ST / Amiga depackers**: original and disassembled 68000 routines by their respective authors (Axe / Delight, Altair / Vmax, The Replicants, The Carebears, The Pompey Pirates, Automation, The Medway Boys, and others) are preserved for historical compatibility and research.

## ZX0 BSD-3-Clause licence

The original ZX0 raw decoder follows Einar Saukas's reference decoder.

BSD 3-Clause License

Copyright (c) 2021, Einar Saukas
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

1. Redistributions of source code must retain the above copyright notice, this
   list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above copyright notice,
   this list of conditions and the following disclaimer in the documentation
   and/or other materials provided with the distribution.

3. Neither the name of the copyright holder nor the names of its
   contributors may be used to endorse or promote products derived from
   this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE
FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

## L-Packer MIT licence

The original Atari bootstrap templates are from L-Packer 1.00.

MIT License

Copyright (c) 2025 Arnaud Carré

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

## Exomizer zlib licence

The original forward protocol-7 raw reader is an altered Rust adaptation of `exodec.c`.

```text
Copyright (c) 2002 - 2005 Magnus Lind.

This software is provided 'as-is', without any express or implied warranty.
In no event will the authors be held liable for any damages arising from
the use of this software.

Permission is granted to anyone to use this software for any purpose,
including commercial applications, and to alter it and redistribute it
freely, subject to the following restrictions:

  1. The origin of this software must not be misrepresented; you must not
  claim that you wrote the original software. If you use this software in a
  product, an acknowledgment in the product documentation would be
  appreciated but is not required.

  2. Altered source versions must be plainly marked as such, and must not
  be misrepresented as being the original software.

  3. This notice may not be removed or altered from any source distribution.
```
