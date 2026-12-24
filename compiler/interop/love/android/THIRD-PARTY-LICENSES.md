# Third-party notices — Native LÖVE Android

The Android APK is built from the pinned upstream `love2d/love` 11.5 engine
(`6eb8d546736d5915a8b5af30b2cf33456dfdcb1a`, zlib license) and the pinned
`love2d/love-android` 11.5 project
(`7a32a370f9446581678dc2e7fbc4af3aac4643e6`), which vendors the libraries
below.  Nothing from those trees is vendored in this repository; the build
script fetches the pinned tarball and verifies its SHA-256
(`d75018e3dda128db41cfa89f9f71786d87f3a8a17c02f0fd6952d0c550a2e687`).
LuaNC Native (TermLib, MIT) replaces LuaJIT.

| Component | Version in love-android 11.5 | License | Full text in upstream tree |
| --- | --- | --- | --- |
| LÖVE | 11.5 (`6eb8d54`) | zlib | `license.txt` |
| love-android | 11.5 (`7a32a37`) | zlib | `license.txt` |
| SDL2 | vendored in love-android | zlib | `love/src/jni/SDL2/LICENSE.txt` |
| OpenAL Soft | 1.21.0 (vendored) | LGPL-2.1-or-later | `love/src/jni/openal-soft/COPYING` |
| Oboe | vendored | Apache-2.0 | `love/src/jni/oboe/LICENSE` |
| mpg123 | 1.17.0 (vendored) | LGPL-2.1-or-later | `love/src/jni/mpg123-1.17.0/COPYING` |
| libogg | 1.3.2 | BSD-3-Clause | `love/src/jni/libogg-1.3.2/COPYING` |
| libvorbis | 1.3.5 | BSD-3-Clause | `love/src/jni/libvorbis-1.3.5/COPYING` |
| libtheora | 1.2.0alpha1 | BSD-3-Clause | `love/src/jni/libtheora-1.2.0alpha1/COPYING` |
| libmodplug | 0.8.8.4 | Public domain | `love/src/jni/libmodplug-0.8.8.4/COPYING` |
| FreeType | vendored | FTL / GPLv2 | `love/src/jni/freetype2/docs/LICENSE.TXT` |
| Box2D | vendored in LÖVE | zlib | `src/libraries/Box2D` |
| PhysFS | vendored in LÖVE | zlib | `src/libraries/physfs` |
| ENet | vendored in LÖVE | MIT | `src/libraries/enet` |
| LuaSocket | vendored in LÖVE | MIT | `src/libraries/luasocket` |
| lodepng, LZ4, Wuff, xxHash, stb, tinyexr, glslang, magpie | vendored in LÖVE | per-project (zlib/BSD/MIT/Apache) | `src/libraries/*` license headers |
| libc++_shared | Android NDK 25.2.9519653 | Apache-2.0 with LLVM exception | NDK `NOTICE` |
| LuaNC Native SDK | TermLib 2026 | MIT | repository `LICENSE`, `compiler/interop/LICENSES.md` |

The package assembler copies LÖVE's license, the LuaNC SDK notices and this
summary into `licenses/`.  LGPL components (OpenAL Soft, mpg123) are linked
dynamically in the APK (`libopenal.so`, `libmpg123.so`) and their complete
source is available from the pinned upstream love-android tarball and the
URLs recorded above; no modifications are made to them by this project.
