#!/bin/sh
set -eu
APP=${NETVISTA_BUILD_APP_PATH:-"NetVista Studio.app"}
SIGNING_IDENTITY=${CODESIGN_IDENTITY:--}
case "$APP" in *.app) ;; *) echo "Build destination must name an .app bundle." >&2; exit 1 ;; esac
CACHE_DIR=$(mktemp -d /private/tmp/netvista_studio_swift_cache.XXXXXX)
trap 'rm -rf "$CACHE_DIR"' EXIT HUP INT TERM
mkdir -p "$APP/Contents/MacOS"
mkdir -p "$APP/Contents/Resources"
mkdir -p "$APP/Contents/Helpers"
if [ "${NETVISTA_REUSE_MODELING_RUNTIME:-0}" = "1" ]; then
    # An explicit local incremental build can reuse the verified helper copied
    # into a staging bundle. Normal/release builds still build from pinned source.
    HELPER="$APP/Contents/Helpers/modeling-runtime/llama-completion"
    if [ ! -x "$HELPER" ] || ! codesign --verify --strict "$HELPER"; then
        echo "Cannot reuse a missing or invalid modeling helper." >&2; exit 1
    fi
    "$HELPER" --version > "$CACHE_DIR/modeling-version.txt" 2>&1
    if ! grep -F '1537a0a8b2f8711d840878b0a0677ab2213c882c' "$CACHE_DIR/modeling-version.txt" >/dev/null; then
        echo "Refusing a modeling helper from a different source revision." >&2; exit 1
    fi
else
    sh build_modeling_runtime.sh "$APP"
fi
cp NetVistaStudio-Info.plist "$APP/Contents/Info.plist"
if [ "$SIGNING_IDENTITY" = "-" ]; then
    SIGNING_MODE=local-development
else
    SIGNING_MODE=developer-id
fi
/usr/libexec/PlistBuddy -c "Set :NetVistaSigningMode $SIGNING_MODE" "$APP/Contents/Info.plist" 2>/dev/null || \
    /usr/libexec/PlistBuddy -c "Add :NetVistaSigningMode string $SIGNING_MODE" "$APP/Contents/Info.plist"
cp assets/NetVistaStudio.icns "$APP/Contents/Resources/NetVistaStudio.icns"
cp assets/welcome-studio-hero.png "$APP/Contents/Resources/welcome-studio-hero.png"
cp assets/home-video-coast.png "$APP/Contents/Resources/home-video-coast.png"
cp assets/home-photo-petals.png "$APP/Contents/Resources/home-photo-petals.png"
cp assets/home-game-world.png "$APP/Contents/Resources/home-game-world.png"
cp assets/home-modeling.png "$APP/Contents/Resources/home-modeling.png"
mkdir -p "$APP/Contents/Resources/game-runtime"
ditto assets/game-native-runtime "$APP/Contents/Resources/game-native-runtime"
for GAME_RUNTIME_FILE in assets/game-runtime/*; do
    if [ -f "$GAME_RUNTIME_FILE" ]; then
        cp "$GAME_RUNTIME_FILE" "$APP/Contents/Resources/game-runtime/"
    fi
done
CLANG_MODULE_CACHE_PATH="$CACHE_DIR" xcrun swiftc \
    -target arm64-apple-macos11.0 -suppress-warnings \
    -framework Cocoa -framework Security \
    AppUpdateService.swift UpdateInstaller.swift UpdateHelper.swift \
    -o "$APP/Contents/Helpers/NetVistaUpdateHelper"
CLANG_MODULE_CACHE_PATH="$CACHE_DIR" xcrun swiftc \
    -target arm64-apple-macos11.0 \
    -suppress-warnings \
    -framework Cocoa \
    -framework WebKit \
    -framework Carbon \
    -framework AVKit \
    -framework AVFoundation \
    -framework SceneKit \
    -framework ModelIO \
    -framework SpriteKit \
    -framework VideoToolbox \
    -framework Network \
    -framework Security \
    -framework CoreImage \
    -framework CoreML \
    -framework Vision \
    CubeLUT.swift \
    AdvancedGrade.swift \
    UltraKey.swift \
    LocalAIMatte.swift \
    ShareServer.swift \
    ShareCollaboration.swift \
    ShareCompanion.swift \
    SharePreviewRenderer.swift \
    SharePanel.swift \
    AppUpdateService.swift \
    UpdateInstaller.swift \
    UpdateRecovery.swift \
    AppUpdateCoordinator.swift \
    StudioAccount.swift \
    StudioAccountWindow.swift \
    ModModels.swift \
    StudioTheme.swift \
    ModManager.swift \
    ModAuthoring.swift \
    ModCreator.swift \
    ModsStudio.swift \
    StudioWorkspaceUI.swift \
    VideoToolWindows.swift \
    GradeScopes.swift \
    ProfessionalTimelineView.swift \
    NetVistaStudio.swift \
    StudioHome.swift \
    GameRunnerRuntime.swift \
    GameRunnerSteam.swift \
    GameRunnerNativeSteam.swift \
    GameRunnerSetup.swift \
    GameRunnerStartView.swift \
    GameRunnerCatalog.swift \
    GameRunnerLibraryView.swift \
    GameRunnerSteamGames.swift \
    GameRunnerWindow.swift \
    AutoClicker.swift \
    AutoClickerHotkey.swift \
    GameProject.swift \
    GameGraph.swift \
    GameCharacter.swift \
    GameSceneTools.swift \
    GameScripting.swift \
    GameEditingSupport.swift \
    GamePlayerSetup.swift \
    GameGameplayTools.swift \
    GameStarterAdventure.swift \
    GameLevelExit.swift \
    GameLevelExitSetup.swift \
    GameCheckup.swift \
    GameCheckupPanel.swift \
    GamePopupControls.swift \
    GamePopupSetup.swift \
    GameDialogueSetup.swift \
    GameAudio.swift \
    GameScreenBuilder.swift \
    GameModelSupport.swift \
    GameRuntime.swift \
    GameExport.swift \
    GameNativeExport.swift \
    GameLogicPanel.swift \
    GameEditor.swift \
    GameCharacterStudio.swift \
    GameSceneToolsUI.swift \
    GameScriptEditor.swift \
    ModelingDocument.swift \
    ModelingSculpt.swift \
    ModelingGenerators.swift \
    ModelingPhysics.swift \
    ModelingAI.swift \
    ModelingAIModel.swift \
    ModelingTools.swift \
    ModelingEditor.swift \
    PhotoEditor.swift \
    PhotoRaster.swift \
    PhotoDocumentCore.swift \
    PhotoRenderEngine.swift \
    PhotoProjectCodec.swift \
    EffectsStudio.swift \
    NativeTimelineExportEngine.swift \
    ExportWorkspace.swift \
    SceneRigging.swift \
    SceneEditor.swift \
    AdvancedColorStudio.swift \
    -o "$APP/Contents/MacOS/NetVistaStudio"
if [ "$SIGNING_IDENTITY" = "-" ]; then
    codesign --force --sign - "$APP/Contents/Helpers/modeling-runtime/llama-completion"
    codesign --force --sign - "$APP/Contents/Helpers/NetVistaUpdateHelper"
    codesign --force --sign - "$APP"
    echo "Built $APP with a local ad-hoc signature"
elif [ -n "${CODESIGN_KEYCHAIN:-}" ]; then
    codesign --force --options runtime --timestamp --keychain "$CODESIGN_KEYCHAIN" --sign "$SIGNING_IDENTITY" "$APP/Contents/Helpers/modeling-runtime/llama-completion"
    codesign --force --options runtime --timestamp --keychain "$CODESIGN_KEYCHAIN" --sign "$SIGNING_IDENTITY" "$APP/Contents/Helpers/NetVistaUpdateHelper"
    codesign \
        --force \
        --options runtime \
        --timestamp \
        --keychain "$CODESIGN_KEYCHAIN" \
        --sign "$SIGNING_IDENTITY" \
        "$APP"
    codesign --verify --deep --strict --verbose=2 "$APP"
    echo "Built $APP with Developer ID: $SIGNING_IDENTITY"
else
    codesign --force --options runtime --timestamp --sign "$SIGNING_IDENTITY" "$APP/Contents/Helpers/modeling-runtime/llama-completion"
    codesign --force --options runtime --timestamp --sign "$SIGNING_IDENTITY" "$APP/Contents/Helpers/NetVistaUpdateHelper"
    codesign \
        --force \
        --options runtime \
        --timestamp \
        --sign "$SIGNING_IDENTITY" \
        "$APP"
    codesign --verify --deep --strict --verbose=2 "$APP"
    echo "Built $APP with Developer ID: $SIGNING_IDENTITY"
fi
if [ "$SIGNING_IDENTITY" = "-" ]; then
    sh Tests/check_macos_signing.sh "$APP"
else
    sh Tests/check_macos_signing.sh --release "$APP"
fi
