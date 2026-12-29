import QtQuick
import QtQuick.Window
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import "Grab.js" as Grab
import "Confirm.mjs" as Confirm

// The live preview window (ADR-0003). Reusable, host-agnostic component:
// every input arrives as a constructor property, never read from the
// environment — `app/Service.qml` creates one of these per snap (the
// persistent, marketplace-required path), passing the paths bin/omacodesnap's
// selection/highlight pipeline already wrote; `app/Main.qml`'s own
// `OMACODESNAP_MODE=preview` entry point creates one too, for standalone
// testing without the Omarchy shell, filling the same properties from
// `Quickshell.env(...)` itself.
//
// This component never calls `Qt.quit()` — that would end whichever
// process hosts it, which is catastrophic when the host is the shared
// Omarchy shell process. Every place the old standalone window used to
// quit instead calls `closeOverlay()`, which emits `overlayClosed` (a
// distinct signal from Window's own built-in `closed`, which still fires
// on a real WM-initiated close and is also wired to `closeOverlay()`
// below) and `destroy()`s this object; each host decides what
// "overlayClosed" means for it (the service clears its tracked reference,
// Main.qml's test entry point quits the process — see there).
//
// Every colour below comes from `input.theme.colors`; nothing is a literal
// (the `Qt.rgba(0, 0, 0, 1)` fallbacks below are the same "nothing has
// loaded yet" placeholder `app/Snap.qml` already uses, never a real theme
// colour). No `QtQuick.Controls` import: buttons and the language popup are
// plain `Rectangle` + `Text` + `MouseArea`.
FloatingWindow {
    id: previewWindow
    title: "OmaCodeSnap"

    signal overlayClosed()

    // Stay unmapped until the frame has its real, final size. `implicitWidth`
    // /`implicitHeight` below settle across several bindings re-evaluating as
    // the object tree finishes construction (snapItem starts at 0x0 before
    // its own `winWidth`/`winHeight` bindings resolve); a `FloatingWindow`
    // only takes implicitWidth/implicitHeight as a size *hint* at the moment
    // it is first shown to the compositor, not as a live binding thereafter.
    // Mapping while still 0x0-ish locks the real Wayland surface at that
    // early, too-small size, and the code never becomes fully visible even
    // though the QML-side properties go on to compute the right answer.
    // Deferring `visible` until content is truly settled means the window
    // is only ever mapped once, at its final size.
    visible: snapItem.ready

    // --- Named constants (every size/radius/opacity below is one of these) ---
    readonly property int margin: 16
    readonly property int barHeight: 56
    readonly property int buttonRadius: 8
    readonly property int buttonPaddingX: 14
    readonly property int buttonSpacing: 8
    readonly property int barPaddingX: 12
    readonly property real fitFraction: 0.8
    // Wide enough for every button in the bar. When something needs
    // confirming, room for the longer "anyway" label is there from the
    // start, so the first press never resizes the window.
    readonly property int minWindowWidth: needsConfirm ? 750 : 690
    readonly property int secretStripHeight: 64
    readonly property int labelPixelSize: 13
    readonly property int smallPixelSize: 11
    readonly property int popupItemHeight: 30
    readonly property int popupMaxVisible: 8
    readonly property int popupWidth: 180
    readonly property int popupBorderWidth: 1
    readonly property int wrapStepButtonSize: 22
    readonly property int wrapWidthLabelWidth: 28
    readonly property int wrapWidthStep: 10
    readonly property int wrapWidthMin: 20
    readonly property int wrapWidthMax: 240
    // How long after Snap.ready to wait before an OMACODESNAP_AUTO action runs
    // or a Copy/Save grab fires, so the last frame (blur, SVG decode) has
    // settled — same reasoning as Main.qml's render mode.
    readonly property int settleDelayMs: 250

    // --- Inputs (set by whoever creates this: Service.qml or Main.qml's
    // standalone test entry point) ---
    property string inputPath: ""
    property string requestPath: ""
    property string rootDir: ""
    property string previewPngPath: ""
    property string autoMode: ""
    // Empty means "use the default path"; see `shotPath` below.
    property string shotPathOverride: ""
    // OMACODESNAP_AUTO="lang:<id>" (e.g. "lang:python", "lang:plain") drives the
    // language selector through the exact same code path a popup click
    // uses (selectLanguage), waits for the re-highlight to land, then takes
    // a shot-style picture and quits — so the popup's own re-highlight flow
    // is verifiable without a human click, the same way copy/save/shot are.
    readonly property string autoLangId: autoMode.indexOf("lang:") === 0 ? autoMode.slice("lang:".length) : ""
    // OMACODESNAP_AUTO="wrap:<off|on|N>" drives the wrap toggle/stepper through
    // the exact same code path a click uses (toggleWrap/setWrapWidth),
    // mirroring "lang:<id>" above for the same reason: verifiable without a
    // human click.
    readonly property string autoWrapArg: autoMode.indexOf("wrap:") === 0 ? autoMode.slice("wrap:".length) : ""
    // Where OMACODESNAP_AUTO=shot|lang:<id> saves a picture of this bar for
    // review; overridable so a reviewer/builder can point it anywhere.
    readonly property string shotPath: shotPathOverride !== "" ? shotPathOverride : (rootDir + "/docs/agentile/specs/0006-preview-and-capture/preview-shot.png")

    property var input: null
    property var request: null
    property bool languageBusy: false
    property bool popupOpen: false
    // True from the start of a grab until its image has been written.
    property bool grabbing: false
    property bool autoStarted: false
    property bool _closing: false

    readonly property var theme: input ? input.theme : null
    readonly property var colors: theme ? theme.colors : null
    // `var`, not `string`: `input.snap.language` is JS `null` for "plain" —
    // a QML `string` property would coerce that to `""`, losing the value
    // the `=== null` checks below (and the popup's "plain" entry) rely on.
    readonly property var currentLanguage: input && input.snap ? input.snap.language : null
    readonly property var languageOptions: input && input.languages ? ["plain"].concat(input.languages) : ["plain"]
    // Wrap state round-trips through `input.snap` exactly like
    // `currentLanguage` above — never tracked separately in QML — so a
    // language change and a wrap change can never silently clobber each
    // other's setting: `reHighlight()` below always resends both.
    readonly property bool wrapEnabled: input && input.snap ? input.snap.wrap !== false : true
    readonly property int wrapWidth: input && input.snap && typeof input.snap.wrapWidth === "number" ? input.snap.wrapWidth : 80
    // The secret check (lib/secrets.mjs) ran with the highlighting; this only
    // shows its answer. An answer that is missing or failed is treated like
    // a finding: "not checked" must never look like "nothing found".
    readonly property var secretCheck: input && input.secrets ? input.secrets : null
    readonly property bool needsConfirm: input !== null && (secretCheck === null || secretCheck.ok !== true || secretCheck.findings.length > 0)
    readonly property string secretSummary: secretCheck ? secretCheck.summary : "The check for secrets did not run on this snap"
    // Whether flagged values are replaced in this snap. Round-trips through
    // `input` like the wrap state, so a language or wrap change keeps it.
    readonly property bool secretsHidden: secretCheck !== null && secretCheck.hidden === true
    readonly property bool secretsShown: needsConfirm && secretCheck !== null && secretCheck.ok === true && !secretsHidden
    property var confirmState: Confirm.IDLE
    onInputChanged: confirmState = Confirm.IDLE
    readonly property int stripHeight: needsConfirm ? secretStripHeight : 0

    readonly property string picturesDir: request && request.pictures ? request.pictures : ""

    // Same Hyprland-scale correction as Main.qml's render mode; see Grab.js.
    readonly property var monitor: Hyprland.monitors.values.find(m => previewWindow.screen && m.name === previewWindow.screen.name) ?? null
    readonly property real screenScale: monitor && monitor.scale > 0 ? monitor.scale : Screen.devicePixelRatio

    readonly property real maxContentWidth: (previewWindow.screen ? previewWindow.screen.width : 1280) * fitFraction
    readonly property real maxContentHeight: (previewWindow.screen ? previewWindow.screen.height : 800) * fitFraction

    // Two scales, because the window's size and the frame's size can
    // disagree. `idealFit` is the scale the frame would get in a window
    // sized for it (never upscaled past 1, never so large the window would
    // exceed fitFraction of the screen); it drives the window's ideal size.
    // `fit` is the scale it actually gets, from the space the window really
    // has, so the frame always fits and is never cropped even before (or
    // without) the window being resized to match.
    readonly property real idealFit: {
        if (!snapItem || snapItem.width <= 0 || snapItem.height <= 0) return 1;
        const byWidth = (maxContentWidth - 2 * margin) / snapItem.width;
        const byHeight = (maxContentHeight - barHeight - stripHeight - 2 * margin) / snapItem.height;
        return Math.min(1, byWidth, byHeight);
    }
    readonly property real fit: {
        if (!snapItem || snapItem.width <= 0 || snapItem.height <= 0) return 1;
        return Math.min(1, stageArea.width / snapItem.width, stageArea.height / snapItem.height);
    }

    readonly property int idealWidth: Math.round(Math.max(minWindowWidth, Math.min(snapItem.width * idealFit + 2 * margin, maxContentWidth)))
    readonly property int idealHeight: Math.round(Math.min(snapItem.height * idealFit + barHeight + stripHeight + 2 * margin, maxContentHeight))

    implicitWidth: idealWidth
    implicitHeight: idealHeight

    // A `FloatingWindow` takes implicitWidth/implicitHeight only as a hint
    // when it is first mapped (see `visible` above), so when the frame
    // changes size later (a different wrap width or language), the window
    // is asked to follow through Hyprland. Hyprland keeps the window's
    // centre where it was, so a window the user has moved stays put. The
    // dispatch carries only integers and this window's own fixed title.
    // Debounced: a re-highlight settles the frame's size over a few
    // bindings, and one resize at the end is enough.
    onIdealWidthChanged: if (visible) resizeTimer.restart()
    onIdealHeightChanged: if (visible) resizeTimer.restart()

    Timer {
        id: resizeTimer
        interval: 60
        onTriggered: {
            if (previewWindow.width === previewWindow.idealWidth && previewWindow.height === previewWindow.idealHeight) return;
            Hyprland.dispatch("hl.dsp.window.resize({ window = \"title:^(OmaCodeSnap)$\", x = "
                + previewWindow.idealWidth + ", y = " + previewWindow.idealHeight + " })");
        }
    }

    color: colors ? colors.background : Qt.rgba(0, 0, 0, 1)

    // Emits `closed` and destroys this overlay. Every place that used to
    // call `Qt.quit()` calls this instead — see the header comment.
    //
    // Found live testing the wrap toggle's own OMACODESNAP_AUTO path
    // (2026-09-09), pre-existing and unrelated to wrap itself — reproduces
    // just as well with OMACODESNAP_AUTO=lang:<id> the moment its own
    // re-highlight genuinely fails (a bad --request path, here): the
    // "Re-highlight failed" notification's own close-when-done path called
    // `previewWindow.destroy()` from inside a `Process.onExited` handler and
    // threw "Invalid attempt to destroy() an indestructible object" —
    // `doShot()`'s own close, from a `grabToImage` callback, never hit this.
    // `_closing` makes a second `closeOverlay()` call (this window's own
    // `onClosed` firing during teardown) a no-op, and deferring the actual
    // `destroy()` one tick with `Qt.callLater` clears it entirely — verified
    // against both the normal reload-then-shot path and this exact failure
    // path, each end to end through a real `qs -p app/Main.qml` run.
    function closeOverlay() {
        if (previewWindow._closing) return;
        previewWindow._closing = true;
        previewWindow.overlayClosed();
        Qt.callLater(function () { previewWindow.destroy(); });
    }

    onClosed: previewWindow.closeOverlay()

    // --- Data ----------------------------------------------------------
    FileView {
        id: inputFile
        path: previewWindow.inputPath
        blockLoading: true
        watchChanges: false
        printErrors: false
        onLoaded: {
            try {
                previewWindow.input = JSON.parse(text());
            } catch (e) {
                console.error("preview: invalid input JSON at " + previewWindow.inputPath + ": " + e);
            }
            previewWindow.languageBusy = false;
            // Only once an OMACODESNAP_AUTO=lang:<id>|wrap:<...> run's own
            // re-highlight reload lands (autoStarted guards out this same
            // handler firing on the very first, ordinary load at startup) —
            // give the frame a moment to rebuild from the new input before
            // grabbing it.
            if (previewWindow.autoStarted && (previewWindow.autoLangId !== "" || previewWindow.autoWrapArg !== "")) {
                autoLangShotTimer.restart();
            }
        }
        onLoadFailed: (error) => {
            previewWindow.languageBusy = false;
            console.error("preview: could not read " + previewWindow.inputPath + ": " + error);
        }
    }

    FileView {
        id: requestFile
        path: previewWindow.requestPath
        blockLoading: true
        printErrors: false
        onLoaded: {
            try {
                previewWindow.request = JSON.parse(text());
            } catch (e) {
                console.error("preview: invalid request JSON at " + previewWindow.requestPath + ": " + e);
            }
        }
        onLoadFailed: (error) => console.error("preview: could not read " + previewWindow.requestPath + ": " + error);
    }

    // Re-highlights with a different language (the language selector).
    Process {
        id: languageProcess
        stdinEnabled: false
        onExited: (exitCode, exitStatus) => {
            // On success, still busy until the reload lands: until then the
            // preview shows the old snap.
            if (exitCode === 0) {
                inputFile.reload();
            } else {
                previewWindow.languageBusy = false;
                previewWindow.notify("OmaCodeSnap", "Re-highlight failed (see terminal)");
            }
        }
    }

    // `wl-copy`'s only shell use on the whole run path: it sees nothing but
    // this run's own rendered PNG path, never selection text.
    Process {
        id: copyProcess
        stdinEnabled: false
        onExited: (exitCode, exitStatus) => {
            if (exitCode === 0) {
                previewWindow.notify("OmaCodeSnap", "Copied to clipboard");
            } else {
                previewWindow.notify("OmaCodeSnap", "Copy failed: install the wl-clipboard package");
            }
        }
    }

    // The Markdown goes in through stdin, so like the selection it is never
    // in an argument list or a shell string.
    Process {
        id: markdownProcess
        command: ["sh", "-c", 'exec wl-copy --type "text/plain;charset=utf-8"']
        onStarted: {
            write(previewWindow.input.markdown);
            stdinEnabled = false;
        }
        onExited: (exitCode, exitStatus) => {
            if (exitCode === 0) {
                previewWindow.notify("OmaCodeSnap", "Copied as Markdown");
            } else {
                previewWindow.notify("OmaCodeSnap", "Copy failed: install the wl-clipboard package");
            }
        }
    }

    Process {
        id: notifyProcess
        stdinEnabled: false
        onExited: (exitCode, exitStatus) => previewWindow.finishAutoIfDue()
    }

    function notify(summary, body) {
        notifyProcess.command = ["notify-send", summary, body];
        notifyProcess.running = true;
    }

    // Closes once the auto-triggered action's own notification has finished,
    // so `OMACODESNAP_AUTO=copy|save|markdown` is verifiable end to end
    // (notification text included) without a human, then closes — never left
    // open.
    function finishAutoIfDue() {
        // Also covers a failed OMACODESNAP_AUTO=lang:<id>|wrap:<...> re-highlight
        // (its "Re-highlight failed" notification runs through here too, via
        // languageProcess.onExited) — the window must not sit open forever
        // just because the CLI call failed.
        if (previewWindow.autoMode === "copy" || previewWindow.autoMode === "save" || previewWindow.autoMode === "markdown" || previewWindow.autoLangId !== "" || previewWindow.autoWrapArg !== "") {
            previewWindow.closeOverlay();
        }
    }

    // Every re-highlight (a language pick, the wrap toggle, or a wrap-width
    // step) reruns the whole CLI from `requestPath` and always resends
    // *both* `--language` and `--wrap`/`--wrap-width` — never just the one
    // that changed — because each run is a fresh `prepareSnap` from
    // scratch: whichever of the two isn't explicitly repeated would silently
    // reset to the CLI's own default instead of staying as the user left it.
    // `saveWrap` (the Wrap toggle and the width stepper, not a language
    // pick) adds `--save-wrap`, so the wrap setting chosen here becomes the
    // default for the next snap (lib/settings.mjs).
    // Refused while an image is being grabbed: the reload could replace the
    // snap under the grab with one nobody has confirmed (Neovim's selection
    // is read afresh each time).
    function reHighlight(lang, wrapOn, width, saveWrap, showSecrets = previewWindow.secretsShown) {
        if (previewWindow.languageBusy || previewWindow.grabbing) return;
        previewWindow.languageBusy = true;
        const command = [
            "node", previewWindow.rootDir + "/lib/snap.mjs",
            "--request", previewWindow.requestPath,
            "--language", lang,
            wrapOn ? "--wrap" : "--no-wrap",
            "--wrap-width", String(width),
            "--out", previewWindow.inputPath,
        ];
        if (saveWrap) command.push("--save-wrap");
        if (showSecrets) command.push("--show-secrets");
        languageProcess.command = command;
        languageProcess.running = true;
    }

    function selectLanguage(lang) {
        previewWindow.popupOpen = false;
        if (lang === previewWindow.currentLanguage || (lang === "plain" && previewWindow.currentLanguage === null)) return;
        previewWindow.reHighlight(lang, previewWindow.wrapEnabled, previewWindow.wrapWidth, false);
    }

    function toggleWrap() {
        const lang = previewWindow.currentLanguage === null ? "plain" : previewWindow.currentLanguage;
        previewWindow.reHighlight(lang, !previewWindow.wrapEnabled, previewWindow.wrapWidth, true);
    }

    // Hidden is the default; a wrong guess has to be reversible.
    function toggleSecrets() {
        if (!previewWindow.secretsHidden && !previewWindow.secretsShown) return;
        const lang = previewWindow.currentLanguage === null ? "plain" : previewWindow.currentLanguage;
        previewWindow.reHighlight(lang, previewWindow.wrapEnabled, previewWindow.wrapWidth, false, previewWindow.secretsHidden);
    }

    function setWrapWidth(width) {
        const clamped = Math.max(previewWindow.wrapWidthMin, Math.min(previewWindow.wrapWidthMax, width));
        if (clamped === previewWindow.wrapWidth) return;
        const lang = previewWindow.currentLanguage === null ? "plain" : previewWindow.currentLanguage;
        previewWindow.reHighlight(lang, previewWindow.wrapEnabled, clamped, true);
    }

    function cycleLanguage(step) {
        const options = previewWindow.languageOptions;
        if (options.length === 0) return;
        const current = previewWindow.currentLanguage === null ? "plain" : previewWindow.currentLanguage;
        let index = options.indexOf(current);
        if (index === -1) index = 0;
        index = (index + step + options.length) % options.length;
        previewWindow.selectLanguage(options[index]);
    }

    // The only way to an output: every key, button and OMACODESNAP_AUTO
    // action comes through here, so none can skip the confirmation
    // (tests/confirm.test.mjs checks that). Returns whether it ran.
    function requestAction(action) {
        previewWindow.popupOpen = false;
        if (previewWindow.input === null || previewWindow.languageBusy || previewWindow.grabbing) return false;
        const result = Confirm.press(previewWindow.confirmState, action, previewWindow.needsConfirm, Date.now());
        previewWindow.confirmState = result.state;
        if (!result.run) return false;
        if (action === "copy") previewWindow.doCopy();
        else if (action === "save") previewWindow.doSave();
        else if (action === "markdown") previewWindow.doMarkdown();
        return true;
    }

    // Grabs the snap at export size and hands the result to `done`.
    // `failure` is the notification if the grab cannot start, in which case
    // its callback never comes.
    function grabSnap(failure, done) {
        const size = Grab.exportSize(snapItem, snapItem.exportScale, previewWindow.screenScale);
        previewWindow.grabbing = true;
        const started = snapItem.grabToImage(function (result) {
            done(result);
            previewWindow.grabbing = false;
        }, Qt.size(size.width, size.height));
        if (!started) {
            previewWindow.grabbing = false;
            previewWindow.notify("OmaCodeSnap", failure);
        }
    }

    function doMarkdown() {
        if (markdownProcess.running) return;
        markdownProcess.stdinEnabled = true;
        markdownProcess.running = true;
    }

    function doCopy() {
        previewWindow.grabSnap("Copy failed: could not render the image", function (result) {
            if (!result.saveToFile(previewWindow.previewPngPath)) {
                previewWindow.notify("OmaCodeSnap", "Copy failed: could not render the image");
                return;
            }
            copyProcess.command = ["sh", "-c", 'exec wl-copy --type image/png < "$1"', "omacodesnap", previewWindow.previewPngPath];
            copyProcess.running = true;
        });
    }

    function doSave() {
        const dir = previewWindow.picturesDir !== "" ? previewWindow.picturesDir : (Quickshell.env("HOME") + "/Pictures");
        const path = dir + "/omacodesnap-" + Qt.formatDateTime(new Date(), "yyyy-MM-dd_HH-mm-ss") + ".png";
        previewWindow.grabSnap("Save failed", function (result) {
            if (result.saveToFile(path)) {
                previewWindow.notify("OmaCodeSnap", "Saved " + path);
            } else {
                previewWindow.notify("OmaCodeSnap", "Save failed");
            }
        });
    }

    function doShot() {
        contentRoot.grabToImage(function (result) {
            result.saveToFile(previewWindow.shotPath);
            previewWindow.closeOverlay();
        });
    }

    function runAuto() {
        if (previewWindow.autoStarted || previewWindow.autoMode === "") return;
        previewWindow.autoStarted = true;
        if (previewWindow.autoMode === "copy" || previewWindow.autoMode === "save" || previewWindow.autoMode === "markdown") {
            // Waiting for a confirmation nobody will give: record what the
            // preview shows and close.
            if (!previewWindow.requestAction(previewWindow.autoMode)) previewWindow.doShot();
        } else if (previewWindow.autoMode === "shot") previewWindow.doShot();
        else if (previewWindow.autoLangId !== "") {
            // selectLanguage() no-ops (never starts languageProcess, never
            // reloads) when the requested language is already current —
            // going through it anyway for an already-current language would
            // leave nothing to ever trigger autoLangShotTimer, and the
            // window would sit open forever instead of closing.
            const current = previewWindow.currentLanguage === null ? "plain" : previewWindow.currentLanguage;
            if (previewWindow.autoLangId === current) previewWindow.doShot();
            else previewWindow.selectLanguage(previewWindow.autoLangId);
        } else if (previewWindow.autoWrapArg !== "") {
            // Same already-there guard as autoLangId just above: no-op
            // straight to doShot() when the requested state is already
            // current, so there is always something to trigger
            // autoLangShotTimer and the window still closes.
            if (previewWindow.autoWrapArg === "off") {
                if (!previewWindow.wrapEnabled) previewWindow.doShot();
                else previewWindow.toggleWrap();
            } else if (previewWindow.autoWrapArg === "on") {
                if (previewWindow.wrapEnabled) previewWindow.doShot();
                else previewWindow.toggleWrap();
            } else {
                const width = Number(previewWindow.autoWrapArg);
                if (!previewWindow.wrapEnabled || width === previewWindow.wrapWidth) previewWindow.doShot();
                else previewWindow.setWrapWidth(width);
            }
        } else previewWindow.closeOverlay(); // "none" (or an unrecognised value): just prove the window opened cleanly.
    }

    Timer {
        id: autoTimer
        interval: previewWindow.settleDelayMs
        onTriggered: previewWindow.runAuto()
    }

    // Fires once `inputFile`'s onLoaded sees the OMACODESNAP_AUTO=lang:<id>
    // re-highlight's own reload land (see there); doShot() saves and closes.
    Timer {
        id: autoLangShotTimer
        interval: previewWindow.settleDelayMs
        onTriggered: previewWindow.doShot()
    }

    // --- UI --------------------------------------------------------------
    Item {
        id: contentRoot
        anchors.fill: parent

        // The window's own `color` fills the real window surface, but a
        // grabToImage() of an *Item* (rather than the window) renders an
        // offscreen texture that starts transparent regardless — without an
        // explicit opaque backing rectangle here, OMACODESNAP_AUTO=shot's
        // grab of `contentRoot` showed the gap between the frame and the
        // bar as flattened white instead of the theme's background.
        Rectangle {
            anchors.fill: parent
            color: previewWindow.colors ? previewWindow.colors.background : Qt.rgba(0, 0, 0, 1)
        }

        FocusScope {
            id: keyScope
            anchors.fill: parent
            focus: true

            Keys.onPressed: (event) => {
                if (previewWindow.popupOpen) {
                    if (event.key === Qt.Key_Escape) {
                        previewWindow.popupOpen = false;
                        event.accepted = true;
                    }
                    return;
                }
                // A held key repeats; that is still one press.
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    if (!event.isAutoRepeat) previewWindow.requestAction("copy");
                    event.accepted = true;
                } else if (event.key === Qt.Key_S) {
                    if (!event.isAutoRepeat) previewWindow.requestAction("save");
                    event.accepted = true;
                } else if (event.key === Qt.Key_M) {
                    if (!event.isAutoRepeat) previewWindow.requestAction("markdown");
                    event.accepted = true;
                } else if (event.key === Qt.Key_H) {
                    if (!event.isAutoRepeat) previewWindow.toggleSecrets();
                    event.accepted = true;
                } else if (event.key === Qt.Key_Escape) {
                    previewWindow.closeOverlay();
                    event.accepted = true;
                } else if (event.key === Qt.Key_Left) {
                    previewWindow.cycleLanguage(-1);
                    event.accepted = true;
                } else if (event.key === Qt.Key_Right) {
                    previewWindow.cycleLanguage(1);
                    event.accepted = true;
                }
            }

            Item {
                id: stageArea
                x: previewWindow.margin
                y: previewWindow.margin
                width: Math.max(1, previewWindow.width - 2 * previewWindow.margin)
                height: Math.max(1, previewWindow.height - previewWindow.barHeight - previewWindow.stripHeight - 2 * previewWindow.margin)
                clip: true

                // Centred in whatever space the window has: scaled from
                // the top-left corner, then offset by half the space left
                // over in each direction.
                Snap {
                    id: snapItem
                    input: previewWindow.input
                    scale: previewWindow.fit
                    transformOrigin: Item.TopLeft
                    x: Math.max(0, (stageArea.width - width * previewWindow.fit) / 2)
                    y: Math.max(0, (stageArea.height - height * previewWindow.fit) / 2)

                    onReadyChanged: if (ready) autoTimer.start()
                }
            }

            // Closes the language popup on an outside click. Declared here —
            // after the code area, before the bar and its buttons — so
            // normal (z: 0) stacking order puts the bar's own buttons above
            // this and still clickable while the popup is open; the popup
            // itself (z: 10, below) is above both.
            MouseArea {
                anchors.fill: parent
                visible: previewWindow.popupOpen
                onClicked: previewWindow.popupOpen = false
            }

            // --- Possible secrets: shown from the moment the preview opens ---
            Rectangle {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: bar.top
                height: previewWindow.stripHeight
                visible: previewWindow.needsConfirm
                color: previewWindow.colors ? previewWindow.colors.lighter_background : Qt.rgba(0, 0, 0, 1)

                Rectangle {
                    id: secretsButton
                    anchors.right: parent.right
                    anchors.rightMargin: previewWindow.barPaddingX
                    anchors.verticalCenter: parent.verticalCenter
                    visible: previewWindow.secretsHidden || previewWindow.secretsShown
                    height: previewWindow.barHeight - 2 * previewWindow.buttonSpacing
                    width: secretsLabel.implicitWidth + 2 * previewWindow.buttonPaddingX
                    radius: previewWindow.buttonRadius
                    color: secretsMouse.containsMouse
                        ? (previewWindow.colors ? previewWindow.colors.selection : Qt.rgba(0, 0, 0, 1))
                        : (previewWindow.colors ? previewWindow.colors.lighter_background : Qt.rgba(0, 0, 0, 1))
                    Text {
                        id: secretsLabel
                        anchors.centerIn: parent
                        text: previewWindow.secretsShown ? "Hide H" : "Show H"
                        textFormat: Text.PlainText
                        color: previewWindow.colors ? previewWindow.colors.foreground : Qt.rgba(0, 0, 0, 1)
                        font.family: "monospace"
                        font.pixelSize: previewWindow.labelPixelSize
                    }
                    MouseArea {
                        id: secretsMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: previewWindow.toggleSecrets()
                    }
                }

                Column {
                    anchors.left: parent.left
                    anchors.right: secretsButton.left
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.leftMargin: previewWindow.barPaddingX + previewWindow.buttonPaddingX
                    anchors.rightMargin: previewWindow.buttonSpacing
                    spacing: 2

                    Text {
                        width: parent.width
                        text: previewWindow.secretSummary
                        textFormat: Text.PlainText
                        color: previewWindow.colors ? previewWindow.colors.yellow : Qt.rgba(0, 0, 0, 1)
                        font.family: "monospace"
                        font.pixelSize: previewWindow.labelPixelSize
                        font.bold: true
                        wrapMode: Text.WordWrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                    }

                    Text {
                        width: parent.width
                        text: ({
                            copy: "Press Enter or Copy again to copy it anyway",
                            save: "Press S or Save again to save it anyway",
                            markdown: "Press M or Markdown again to copy it anyway",
                        })[previewWindow.confirmState.armed] ?? "Check for anything missed. Copy, Markdown and Save need a second press"
                        textFormat: Text.PlainText
                        color: previewWindow.colors ? previewWindow.colors.foreground : Qt.rgba(0, 0, 0, 1)
                        font.family: "monospace"
                        font.pixelSize: previewWindow.smallPixelSize
                        elide: Text.ElideRight
                    }
                }
            }

            // --- Bottom bar: [language selector] [warning] ... [Copy] [Markdown] [Save] [Close] ---
            Rectangle {
                id: bar
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                height: previewWindow.barHeight
                color: previewWindow.colors ? previewWindow.colors.lighter_background : Qt.rgba(0, 0, 0, 1)

                Rectangle {
                    id: languageButton
                    anchors.left: parent.left
                    anchors.leftMargin: previewWindow.barPaddingX
                    anchors.verticalCenter: parent.verticalCenter
                    height: previewWindow.barHeight - 2 * previewWindow.buttonSpacing
                    width: languageLabel.implicitWidth + 2 * previewWindow.buttonPaddingX
                    radius: previewWindow.buttonRadius
                    color: languageMouse.containsMouse || previewWindow.popupOpen
                        ? (previewWindow.colors ? previewWindow.colors.selection : Qt.rgba(0, 0, 0, 1))
                        : Qt.rgba(0, 0, 0, 0)

                    Text {
                        id: languageLabel
                        anchors.centerIn: parent
                        text: previewWindow.languageBusy ? "…" : (previewWindow.currentLanguage ?? "plain")
                        textFormat: Text.PlainText
                        color: previewWindow.colors ? previewWindow.colors.foreground : Qt.rgba(0, 0, 0, 1)
                        font.family: "monospace"
                        font.pixelSize: previewWindow.labelPixelSize
                    }

                    MouseArea {
                        id: languageMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: previewWindow.popupOpen = !previewWindow.popupOpen
                    }
                }

                // --- Wrap toggle + width stepper, just right of the language selector ---
                Rectangle {
                    id: wrapButton
                    anchors.left: languageButton.right
                    anchors.leftMargin: previewWindow.buttonSpacing
                    anchors.verticalCenter: parent.verticalCenter
                    height: previewWindow.barHeight - 2 * previewWindow.buttonSpacing
                    width: wrapLabel.implicitWidth + 2 * previewWindow.buttonPaddingX
                    radius: previewWindow.buttonRadius
                    color: previewWindow.wrapEnabled
                        ? (previewWindow.colors ? previewWindow.colors.accent : Qt.rgba(0, 0, 0, 1))
                        : (wrapMouse.containsMouse ? (previewWindow.colors ? previewWindow.colors.selection : Qt.rgba(0, 0, 0, 1)) : Qt.rgba(0, 0, 0, 0))

                    Text {
                        id: wrapLabel
                        anchors.centerIn: parent
                        text: "Wrap"
                        textFormat: Text.PlainText
                        color: previewWindow.wrapEnabled
                            ? (previewWindow.colors ? previewWindow.colors.background : Qt.rgba(0, 0, 0, 1))
                            : (previewWindow.colors ? previewWindow.colors.foreground : Qt.rgba(0, 0, 0, 1))
                        font.family: "monospace"
                        font.pixelSize: previewWindow.labelPixelSize
                    }

                    MouseArea {
                        id: wrapMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: previewWindow.toggleWrap()
                    }
                }

                Row {
                    id: wrapWidthRow
                    anchors.left: wrapButton.right
                    anchors.leftMargin: previewWindow.buttonSpacing
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2
                    visible: previewWindow.wrapEnabled

                    Rectangle {
                        id: wrapWidthDown
                        height: previewWindow.wrapStepButtonSize
                        width: previewWindow.wrapStepButtonSize
                        radius: previewWindow.buttonRadius
                        color: wrapDownMouse.containsMouse ? (previewWindow.colors ? previewWindow.colors.selection : Qt.rgba(0, 0, 0, 1)) : Qt.rgba(0, 0, 0, 0)
                        Text {
                            anchors.centerIn: parent
                            text: "-"
                            textFormat: Text.PlainText
                            color: previewWindow.colors ? previewWindow.colors.foreground : Qt.rgba(0, 0, 0, 1)
                            font.family: "monospace"
                            font.pixelSize: previewWindow.labelPixelSize
                        }
                        MouseArea {
                            id: wrapDownMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: previewWindow.setWrapWidth(previewWindow.wrapWidth - previewWindow.wrapWidthStep)
                        }
                    }

                    Text {
                        id: wrapWidthLabel
                        anchors.verticalCenter: parent.verticalCenter
                        width: previewWindow.wrapWidthLabelWidth
                        horizontalAlignment: Text.AlignHCenter
                        text: String(previewWindow.wrapWidth)
                        textFormat: Text.PlainText
                        color: previewWindow.colors ? previewWindow.colors.foreground : Qt.rgba(0, 0, 0, 1)
                        font.family: "monospace"
                        font.pixelSize: previewWindow.labelPixelSize
                    }

                    Rectangle {
                        id: wrapWidthUp
                        height: previewWindow.wrapStepButtonSize
                        width: previewWindow.wrapStepButtonSize
                        radius: previewWindow.buttonRadius
                        color: wrapUpMouse.containsMouse ? (previewWindow.colors ? previewWindow.colors.selection : Qt.rgba(0, 0, 0, 1)) : Qt.rgba(0, 0, 0, 0)
                        Text {
                            anchors.centerIn: parent
                            text: "+"
                            textFormat: Text.PlainText
                            color: previewWindow.colors ? previewWindow.colors.foreground : Qt.rgba(0, 0, 0, 1)
                            font.family: "monospace"
                            font.pixelSize: previewWindow.labelPixelSize
                        }
                        MouseArea {
                            id: wrapUpMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: previewWindow.setWrapWidth(previewWindow.wrapWidth + previewWindow.wrapWidthStep)
                        }
                    }
                }

                Text {
                    id: warningText
                    anchors.left: wrapWidthRow.right
                    anchors.leftMargin: previewWindow.buttonSpacing
                    anchors.right: actionRow.left
                    anchors.rightMargin: previewWindow.buttonSpacing
                    anchors.verticalCenter: parent.verticalCenter
                    visible: previewWindow.input && previewWindow.input.warnings && previewWindow.input.warnings.length > 0
                    text: previewWindow.input && previewWindow.input.warnings ? previewWindow.input.warnings.join(" · ") : ""
                    textFormat: Text.PlainText
                    color: previewWindow.colors ? previewWindow.colors.yellow : Qt.rgba(0, 0, 0, 1)
                    font.family: "monospace"
                    font.pixelSize: previewWindow.smallPixelSize
                    elide: Text.ElideRight
                }

                Row {
                    id: actionRow
                    anchors.right: parent.right
                    anchors.rightMargin: previewWindow.barPaddingX
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: previewWindow.buttonSpacing

                    Rectangle {
                        id: copyButton
                        height: previewWindow.barHeight - 2 * previewWindow.buttonSpacing
                        width: copyLabel.implicitWidth + 2 * previewWindow.buttonPaddingX
                        radius: previewWindow.buttonRadius
                        color: copyMouse.containsMouse
                            ? (previewWindow.colors ? previewWindow.colors.selection : Qt.rgba(0, 0, 0, 1))
                            : (previewWindow.colors ? previewWindow.colors.accent : Qt.rgba(0, 0, 0, 1))
                        Text {
                            id: copyLabel
                            anchors.centerIn: parent
                            text: previewWindow.confirmState.armed === "copy" ? "Copy anyway ⏎" : "Copy ⏎"
                            textFormat: Text.PlainText
                            color: previewWindow.colors ? previewWindow.colors.background : Qt.rgba(0, 0, 0, 1)
                            font.family: "monospace"
                            font.pixelSize: previewWindow.labelPixelSize
                        }
                        MouseArea {
                            id: copyMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: previewWindow.requestAction("copy")
                        }
                    }

                    Rectangle {
                        id: markdownButton
                        height: previewWindow.barHeight - 2 * previewWindow.buttonSpacing
                        width: markdownLabel.implicitWidth + 2 * previewWindow.buttonPaddingX
                        radius: previewWindow.buttonRadius
                        color: markdownMouse.containsMouse
                            ? (previewWindow.colors ? previewWindow.colors.selection : Qt.rgba(0, 0, 0, 1))
                            : (previewWindow.colors ? previewWindow.colors.lighter_background : Qt.rgba(0, 0, 0, 1))
                        Text {
                            id: markdownLabel
                            anchors.centerIn: parent
                            text: previewWindow.confirmState.armed === "markdown" ? "Markdown anyway M" : "Markdown M"
                            textFormat: Text.PlainText
                            color: previewWindow.colors ? previewWindow.colors.foreground : Qt.rgba(0, 0, 0, 1)
                            font.family: "monospace"
                            font.pixelSize: previewWindow.labelPixelSize
                        }
                        MouseArea {
                            id: markdownMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: previewWindow.requestAction("markdown")
                        }
                    }

                    Rectangle {
                        id: saveButton
                        height: previewWindow.barHeight - 2 * previewWindow.buttonSpacing
                        width: saveLabel.implicitWidth + 2 * previewWindow.buttonPaddingX
                        radius: previewWindow.buttonRadius
                        color: saveMouse.containsMouse
                            ? (previewWindow.colors ? previewWindow.colors.selection : Qt.rgba(0, 0, 0, 1))
                            : (previewWindow.colors ? previewWindow.colors.lighter_background : Qt.rgba(0, 0, 0, 1))
                        Text {
                            id: saveLabel
                            anchors.centerIn: parent
                            text: previewWindow.confirmState.armed === "save" ? "Save anyway S" : "Save S"
                            textFormat: Text.PlainText
                            color: previewWindow.colors ? previewWindow.colors.foreground : Qt.rgba(0, 0, 0, 1)
                            font.family: "monospace"
                            font.pixelSize: previewWindow.labelPixelSize
                        }
                        MouseArea {
                            id: saveMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: previewWindow.requestAction("save")
                        }
                    }

                    Rectangle {
                        id: closeButton
                        height: previewWindow.barHeight - 2 * previewWindow.buttonSpacing
                        width: closeLabel.implicitWidth + 2 * previewWindow.buttonPaddingX
                        radius: previewWindow.buttonRadius
                        color: closeMouse.containsMouse
                            ? (previewWindow.colors ? previewWindow.colors.selection : Qt.rgba(0, 0, 0, 1))
                            : (previewWindow.colors ? previewWindow.colors.lighter_background : Qt.rgba(0, 0, 0, 1))
                        Text {
                            id: closeLabel
                            anchors.centerIn: parent
                            text: "Close Esc"
                            textFormat: Text.PlainText
                            color: previewWindow.colors ? previewWindow.colors.foreground : Qt.rgba(0, 0, 0, 1)
                            font.family: "monospace"
                            font.pixelSize: previewWindow.labelPixelSize
                        }
                        MouseArea {
                            id: closeMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: previewWindow.closeOverlay()
                        }
                    }
                }
            }

            // --- Language popup: a plain themed list, opened above the language button ---
            Rectangle {
                id: languagePopup
                visible: previewWindow.popupOpen
                x: languageButton.x
                y: bar.y - height
                width: previewWindow.popupWidth
                height: Math.min(previewWindow.languageOptions.length, previewWindow.popupMaxVisible) * previewWindow.popupItemHeight
                color: previewWindow.colors ? previewWindow.colors.lighter_background : Qt.rgba(0, 0, 0, 1)
                border.width: previewWindow.popupBorderWidth
                border.color: previewWindow.colors ? previewWindow.colors.selection : Qt.rgba(0, 0, 0, 1)
                radius: previewWindow.buttonRadius
                z: 10

                ListView {
                    anchors.fill: parent
                    anchors.margins: previewWindow.popupBorderWidth
                    clip: true
                    model: previewWindow.languageOptions
                    delegate: Rectangle {
                        required property string modelData
                        width: ListView.view.width
                        height: previewWindow.popupItemHeight
                        color: itemMouse.containsMouse
                            ? (previewWindow.colors ? previewWindow.colors.selection : Qt.rgba(0, 0, 0, 1))
                            : Qt.rgba(0, 0, 0, 0)
                        Text {
                            anchors.left: parent.left
                            anchors.leftMargin: previewWindow.buttonPaddingX
                            anchors.verticalCenter: parent.verticalCenter
                            text: modelData
                            textFormat: Text.PlainText
                            color: previewWindow.colors ? previewWindow.colors.foreground : Qt.rgba(0, 0, 0, 1)
                            font.family: "monospace"
                            font.pixelSize: previewWindow.labelPixelSize
                        }
                        MouseArea {
                            id: itemMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            onClicked: previewWindow.selectLanguage(modelData)
                        }
                    }
                }
            }
        }
    }
}
