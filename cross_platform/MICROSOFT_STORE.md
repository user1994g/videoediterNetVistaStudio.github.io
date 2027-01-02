# NetVista Studio — Windows Store submission

Use the Windows Studio build, not a Mac release, an extracted preview,
or the portable ZIP. Nothing in this build path publishes a release.

1. In [Partner Center](https://aka.ms/submitwindowsapp), select the NetVista
   Studio **MSIX** app (reserve the name first if it is a new product). Open
   **Product management → Product identity**. Copy the three manifest values
   exactly. These are package identifiers, not account credentials.
2. Use a clean checkout of the intended release on Windows x64 with x64 Python
   3.12 and the Windows 11 SDK (MakeAppx). In PowerShell, from `cross_platform`:

   ```powershell
   .\build_store.ps1 -IdentityName (Read-Host 'Package/Identity/Name') `
     -Publisher (Read-Host 'Package/Identity/Publisher') `
     -PublisherDisplayName (Read-Host 'Package/Properties/PublisherDisplayName') `
     -Version (Read-Host 'Numeric Store version, e.g. 1.4.0.0')
   ```

   Choose a version higher than any previous submission, ending in zero.
   The script runs the Windows tests, freezes the native editors, launches all six
   workspaces, checks game movement, source export and bundled FFmpeg, then stages
   and packs the app and logos. The output is
   `dist/NetVistaStudio-<version>-x64.msix`, unsigned for Partner Center.
   Do not distribute it as a standalone installer.
3. Test an appropriately signed test copy on Windows, including launch, import,
   export, account actions, Store updates and uninstall. Run the Windows App
   Certification Kit. Check bundled third-party redistribution requirements,
   the current privacy notice, age rating, price, markets and real Windows
   screenshots before submitting. The Store edition delegates updates to
   Microsoft Store. The portable edition still uses GitHub.

## Draft listing (English)

**NetVista Studio** — A desktop creative suite for Windows, currently in beta.
Arrange video and audio across multiple tracks, split and trim clips, adjust
colour and motion, save your project and export a finished movie. Source media
stays on your device. Available export formats depend on the encoder and your
hardware. Paint and organise layers in Photo Editor, sculpt meshes in 3D Editor,
and build and play 2D and 3D projects in Game Maker. Export source projects
for Python, Three.js or C++ (external developer tools required). Game Runner
opens Steam libraries, installed Steam games and user-selected local Windows games.
Steam is a separate installation and requires your own licences. Auto Clicker
supports timed clicks and editable macros. Back up your projects during the beta.

**Reviewer notes for runFullTrust:** The app runs as a standard-user Win32
desktop application with a Qt interface. It opens local media and project files
and launches a bundled FFmpeg process for preview and export. The optional
Auto Clicker sends user-configured mouse and keyboard input and listens for
start/stop hotkeys when enabled. Game Runner reads local Steam installation
manifests, sends game IDs to the Steam client and opens a local executable only
on user selection and confirmation. Authentication stays in Steam. Game Maker
does not run embedded C++ when opening projects. No administrator privileges are needed.

Privacy notice to review: https://netvistastudio.com/privacy/
