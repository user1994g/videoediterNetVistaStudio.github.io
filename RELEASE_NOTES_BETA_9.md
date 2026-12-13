# NetVista Studio 1.4 Beta 9 — Steam sign-in patch

**Apple Silicon Macs · macOS 11 or later · v1.4.0-beta.9**

**Signing notice:** Like Beta 8, this build is locally signed, not Apple Developer ID signed or notarized. macOS may block it or ask you to reapprove Accessibility access. Do not disable Mac security features.

## Game Runner

- **Open Steam / Sign in** asks the selected Steam client to open its Library, even if Steam is already running. On Mac, Game Runner also brings the app forward and retries launching it directly if the Library link fails.
- **Sync my games…** opens Steam Community in a temporary window. Sign in on Steam’s page, check your profile, select **All Games**, clear any filters, then click **Import games**. You can do this before setting up the desktop Steam client.
- **My games** shows the imported titles. **Installed** shows games found on disk, which may include games installed by other accounts. Cached store visits are no longer suggestions in your library.
- **Clear list** or close Game Runner to forget the imported list. To refresh after changing accounts or buying a game, sync again.

The import uses only game names and IDs shown on Steam’s Games page. It is a snapshot, not a licence check. Games may be missing if the page is filtered, not fully loaded or its layout changes. The website and Steam client have separate sign-ins. Sign into the same account in the Steam client to install or play. Steam decides access. If a title is missing, use the Steam client library directly or enter a Steam store link in Game Runner.

This patch does not change the Windows, Linux or mobile downloads.
