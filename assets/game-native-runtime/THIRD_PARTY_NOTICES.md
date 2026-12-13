# Open-source runtime credits

NetVista native game exports use **raylib 5.5** by Ramon Santamaria and its
contributors for platform windowing, keyboard input, graphics and textures.

- Upstream: https://github.com/raysan5/raylib
- Release: 5.5
- Immutable commit: `c1ab645ca298a2801097931d1079b10ff7eb9df8`
- Archive SHA-256: `be3443c3fb97f7cbd18ae3f0ea2a73e6c1486128df33b639dce7e44070fc285d`
- Licence: unmodified zlib/libpng; the full upstream notice is included at
  `licenses/raylib-LICENSE.txt` and must be kept with source distributions.

No modified raylib source is shipped in this template. CMake downloads the
verified upstream archive at build time. That archive includes raylib's own
third-party dependencies (for example GLFW, stb and miniaudio) and their notices;
retain those notices when redistributing their source. Raylib is not claimed to
be original NetVista work, and its authors do not endorse this application.

`runtime.hpp`, `main.cpp`, the source generator and NetVista SDK are NetVista's
integration code, not a renamed fork of raylib or a rebranded Godot distribution.
Your imported artwork and game code remain subject to their own licences.
