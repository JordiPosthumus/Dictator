<p align="center">
  <img src="assets/dictator-hero.jpg" alt="Dictator — Local AI Voice Co-Pilot & Productivity Super-Helper for macOS" width="100%" />
</p>

<h1 align="center">Dictator</h1>

<p align="center">
  <strong>Not just a dictation app — a zero-friction, low-mental-burden local AI super-helper watching over your shoulder on macOS.</strong>
</p>

<p align="center">
  With the Stargate co-author switched on, talk to it like a colleague: end a dictation with <strong>“Dear Dictator, …”</strong> to steer the rewrite, or start with it and Dictator drafts the whole message for you.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Platform-macOS%2014%2B%20(Apple%20Silicon)-0d9488?style=flat-square" alt="macOS 14+ Apple Silicon" />
  <img src="https://img.shields.io/badge/Speech-mlx--swift%20Metal%20(Zero%20Python)-0284c7?style=flat-square" alt="mlx-swift Metal" />
  <img src="https://img.shields.io/badge/Co--Pilot-Local%20AI%20%2F%20OpenAI--Compatible-10b981?style=flat-square" alt="Local AI First" />
  <img src="https://img.shields.io/badge/License-MIT-64748b?style=flat-square" alt="MIT License" />
</p>

---

## Why Dictator Exists

Most voice apps stop at dumping raw speech-to-text onto your clipboard — or worse, run an aggressive LLM pass that sands your personality down into cold, sterile corporate prose.

**Dictator** is built around a completely different philosophy: **a super-intelligent co-pilot and productivity booster with near-zero mental burden.**

Speak at full conversational speed — think out loud, backtrack mid-sentence, rattle off multi-part engineering prompts, and keep your natural warmth, humor, and upbeat camaraderie. Dictator transcribes your voice locally on Apple Silicon Metal in milliseconds, puts **Raw** on your clipboard immediately so you never wait, and simultaneously streams a **✦ Processed** upgrade beside it that sharpens structure and clarity **without ever stripping your human voice**.

---

## ✉ Dear Dictator: Talk to Your Co-Pilot

Sometimes you know exactly how you want a message improved, or you would rather not write it at all. With the Stargate co-author on, just say so, out loud, in the same breath. Anything you address to **“Dear Dictator”** goes to Dictator, never to the person or AI you are writing to.

| Where you say it | What happens | Example |
| :--- | :--- | :--- |
| **At the end** → *edit mode* | Everything before the note is your message. The note tells Dictator how to improve it, and it takes priority over Dictator's own judgement. | *“Can you look at the memory cap, calm the sparks down, and push the branch. **Dear Dictator, turn this into a numbered list and keep it warm.**”* |
| **At the start** → *draft mode* | The whole dictation is a brief. Dictator writes the complete message from scratch, in your voice, addressed to whoever you are talking to. | *“**Dear Dictator, write Max a short email** saying the demo moves to Friday at 2 and ask if that still works.”* |

A few things are guaranteed:

- **Your note is never pasted.** It is split off inside the app the instant you release the key, before anything reaches the clipboard. It stays out of transcription history and workspace memory; like any run, the local Flight Log keeps the full prompt so you can inspect what was sent.
- **Your brief is never pasted either.** In draft mode Dictator leaves your clipboard untouched until the draft is ready. The left card shows **YOUR BRIEF** with **NOT PASTED**, and the thermometer reads **DRAFT**. Once a draft is accepted, it replaces the brief in transcription history.
- **Questions stay questions.** A brief that says *“ask the agent why the benchmark fails”* produces that question for the agent. Dictator never answers it on the agent's behalf.
- **You can see it was heard.** An amber **✉ Dear Dictator** tag shows your note on the result.
- **SUGGEST still applies.** With SUGGEST on, Dictator may add one useful idea or detail; with it off, both notes and drafts stay polish-only.
- Small speech-to-text slips are fine (*“Dear dictator,”*, *“Dear, Dictator:”*). A passing mention mid-sentence is ignored.

<p align="center">
  <img src="assets/ui-7-dear-dictator-note.png" alt="Dear Dictator edit mode — a trailing note turns the message into a warm numbered list" width="100%" />
</p>
<p align="center">
  <img src="assets/ui-8-dear-dictator-draft.png" alt="Dear Dictator draft mode — a spoken brief becomes a finished email while the brief itself is never pasted" width="100%" />
</p>

---

## Local AI Is the Whole Point

Dictator was designed first and foremost to pair **100% local on-device speech** with **local, private LLMs**:

- **On-Device Metal Speech (`mlx-swift`):** Runs NVIDIA Parakeet TDT natively on Apple Silicon GPUs with zero Python runtime, zero sidecar daemons, tail-only sub-60 ms finalization on key release, and deterministic spoken-number normalization (`"one, two, one, four"` → `1214`).
- **Built for Your Local AI Stack:** Personally run against **Christopher’s recipe via Stargate**, and works seamlessly with any local OpenAI-compatible server — **Stargate / vLLM** (`:30000`), **Ollama** (`:11434`), **LM Studio** (`:1234`), or **`mlx_lm.server`** (`:8080`).
- **No Artificial Output Cap:** Dictator leaves generation length to the model and server—requests omit `max_tokens` and `max_completion_tokens`—and uses an effectively unbounded transport timeout so long reasoning and long drafts are not cut off while the model is still working.
- **Why Local Changes Everything:** When your audio, active-window vision, and rolling workspace memory never leave hardware you control, **you can push context dramatically further** without worrying about cloud data retention.
- **Flexible by Design:** Because Dictator speaks standard OpenAI `/v1/chat/completions` SSE streaming (with 1-click presets and optional macOS Keychain API-key storage), you can point it at a local GPU box on your LAN, a localhost model on your Mac, or any HTTPS endpoint (OpenRouter, OpenAI, etc.) whenever you choose. And if no LLM server is running, Dictator quietly stays in instant local speech mode with zero error spam.

---

## Zero-Friction Cockpit Flow

<p align="center">
  <img src="DictatorIcon.png" alt="Dictator App Icon" width="108" />
</p>

1. **Hold Right `⌘` and Talk:** Words stream live while the HAL 9000 ruby optical iris pulses with your real 3-band voice spectrum.
2. **Release Right `⌘` (Zero Wait):** Your **Raw** transcript is copied to your clipboard the instant you let go. Want raw text with zero delay? Hit **`⌘V`** immediately — Dictator pastes and vanishes in `110 ms`, cancelling any unneeded LLM work. With a Dear Dictator brief, the clipboard stays untouched until the draft is ready.
3. **Living Neural Brain → Side-by-Side Choice + Spiciness Thermometer:** While your model reasons, a translucent neural brain comes alive inside the right card (locking window height so fast thinking tokens never jerk your screen). Impulses fire at irregular, word-driven moments along ridges traced from the glyph's folds, surge in speed, split at junctions or flow straight through them into the next ridge, and drift through mint, cyan, periwinkle, coral, and amber. Junctions swell with a soft afterglow as they fire, and tiny electric sparks crackle off them, so no two thinking sessions ever look the same. The full-height eye cockpit centers the optical iris above the `VISION · MEMORY · AUTO · SUGGEST` switches. The instant it finishes, **Raw** and **✦ Processed** sit side by side inside a consistent `1080 pt` dual-card cockpit with a vertical **Spiciness Thermometer** dead-center between them — **Emerald Green (`NO EDITS`)**, **Calm Sky-Blue (`MODEST`)**, or **Red (`🔥 SPICY`)** — so you know in `0.1 s` whether it made minor polish or a major expansion worth reading before you hit **`⌘V`**.
4. **Double-Tap `⌘⌘` Anytime to Swap:** Want Raw after all — or want to flip back to Processed? Double-tap Command (**`[⌘][⌘] Swap`**) as many times as you like to toggle the glowing armed card, then hit **`⌘V`** to paste and auto-hide.
5. **Fix Once, Remember Forever (`✎` → `+ Remember`):** Click `✎` on either card to tweak a proper noun inline; Dictator spots the correction and offers a 1-click **`+ Remember`** dictionary rule so both local speech post-processing and your LLM co-pilot nail the spelling from then on.

### Dictator in Action

**1. Instant Raw Clipboard + Living Neural Brain (`118 tok/s`)** — Your raw words are armed for `⌘V` the millisecond you release Right `⌘`, while impulses, junction flashes, and sparks race across the neural brain beside a readable thought stream:
<p align="center">
  <img src="assets/ui-1-thinking-cortex.png" alt="Dictator Thinking — Raw Armed on Left, Living Neural Brain on Right" width="100%" />
</p>

**2. Calm Sky-Blue `MODEST` Polish (Gear 2 Co-Pilot)** — Grounds misheard technical shorthand from your active window (`csm 1000000000` → `CSM 1B`) while keeping your upbeat voice intact:
<p align="center">
  <img src="assets/ui-3-blue-modest.png" alt="Dictator Modest Edits — Calm Sky-Blue Spiciness Thermometer" width="100%" />
</p>

**3. Red `🔥 SPICY` Blank-Slate Launchpad (Gear 3 + Interactive `grill-me`)** — Expands a 1-sentence brainstorm into structured product pillars + a concise 1–2 question interactive `grill-me`, lighting the thermometer Red so you know at a `0.1 s` glance to take a quick read before pasting:
<p align="center">
  <img src="assets/ui-4-red-spicy.png" alt="Dictator Spicy Edits — Red Spiciness Thermometer with Gear 3 Product Pillars and Grill-Me" width="100%" />
</p>

**4. Emerald Green `NO EDITS` (Gear 1 Cruise)** — When your spoken sentence is already crisp, Dictator keeps the exact same dual-card frame with an unmistakable Green `CLEAN / NO EDITS` thermometer:
<p align="center">
  <img src="assets/ui-2-green-no-edits.png" alt="Dictator No Edits — Emerald Green Clean Thermometer" width="100%" />
</p>

### Dictator Input: See Exactly What Was Sent

A quiet **Dictator Input** button sits at the top of the HUD while Stargate works and takes the place of the old metadata-row prompt link once a result is ready. Open it to inspect the exact model, mode, target, workspace and transcript prompt, collapsible static system prompt, and the captured window screenshot on its own tab. Copy buttons pull either prompt, and completed runs link straight to their Flight Log entry. Screenshot bytes come from the same in-memory JPEG passed to Stargate and are never written to disk. While the viewer is open, the HUD holds its auto-dismiss timer.

<p align="center">
  <img src="assets/ui-5-dictator-input-prompt.png" alt="Dictator Input — Prompt and Context tab showing the exact user and workspace payload" width="49%" />
  <img src="assets/ui-6-dictator-input-screenshot.png" alt="Dictator Input — Screenshot tab showing the focused-window JPEG" width="49%" />
</p>

---

## Automatic 3-Gear Product Co-Author Engine

Dictator adapts automatically to *who* you are talking to and *what* you are trying to build — keeping your natural warmth and candor intact with zero corporate fluff or preachy QA boilerplate:

- **Target Recipient Gate (AI-first):** Dictator assumes you are talking to an AI unless it is clearly a person or a document. Email, personal messaging, human conversations in Slack or Discord, notes, documents, and social posts get clean first-person prose polish. Everything else, including Claude, Gemini, ChatGPT, or DeepSeek open in a browser, plus agent apps, IDEs, and terminals (`Antigravity`, `Cursor`, `Claude`, `Windsurf`, `Zed`, `Xcode`, `Ghostty`, `iTerm2`), engages the 3-Gear engine:
  - **Gear 1 — Cruise (`NO EDITS` / `MODEST`):** Direct replies, UI/design feedback, status checks, and clear asks get crisp cleanup. Length follows clarity: never padded, never forced shorter.
  - **Gear 2 — Co-Pilot (`MODEST`):** Rapid-fire multi-part requests and screen-dependent shorthand (*"option 2"*, *"that error"*) get grounded from your active window and structured cleanly without unrequested lectures.
  - **Gear 3 — Launchpad (`🔥 SPICY`):** Blank-slate kickoffs (a new app, game, or fresh uncharted concept) keep your excited hook front and center, flesh out the core product/UX pillars that make a `v1` shine, and close by asking the agent for a concise **1–2 question interactive `grill-me`** on open design forks before writing piles of code.

---

## Four Cockpit Switches (`VISION · MEMORY · AUTO · SUGGEST`)

Right underneath the optical eye sit four physical-feeling toggles so you always see — and control — exactly what context is active without digging through menus:

| Switch | What It Does | Privacy & Efficiency Guardrails |
| :--- | :--- | :--- |
| **`VISION`** | Attaches a crisp snapshot of your active window (`ScreenCaptureKit`, downscaled to `<= 1344 px` JPEG) matched by frontmost OS `windowID`, with split-pane air-gapping so adjacent unfocused panes are ignored. | **RAM-only** (never written to disk). Auto-mutes on password managers, secure fields, `.env` / key files, personal chats, and Private/Incognito or unverified browser windows. Falls back cleanly to text-only if a model is non-vision. |
| **`MEMORY`** | Keeps a rolling thread of your recent dictations so multi-turn trains of thought compound effortlessly. Defaults to **45 minutes and 12 turns**, configurable in **Dashboard → Tuning** up to **6 hours and 40 turns** for fast local models. | Air-gapped per session (**conversation title + OS `windowID`**) inside **Current App / Workspace Only** by default so concurrent threads in the same repo never cross-pollute. Uses **immutable `[HH:mm:ss]` prefixes** + 15-minute quantized epochs for **70%+ 256-token KV prefix cache hits** on vLLM / Stargate. Raising the turn limit also raises the history word budget. |
| **`AUTO`** | Automatically refines dictations of 5+ words in the background (`AMBIENT` mode outputs `[NOTE: NO_CHANGE]` when a short phrase is already crisp). | Flick off anytime to run in **Manual Summon** mode — pure local speech by default, double-tap **`⌘⌘`** only when you want the super-helper to elevate a prompt. A “Dear Dictator” note or brief always runs, whatever this switch says. |
| **`SUGGEST`** | Lets Dictator add **one** high-value thing when it clearly makes the message better: the concrete file, error, or option behind a vague *“that”*, numbered questions so none get skipped, or one genuinely useful detail. | On by default and remembered. Never used for nagging, disclaimers, or filler. Flick it off for pure Gear 1 polish, even on big blank-slate asks or drafts. |

### Hover Cards That Tell You the Whole Story

Hover any switch for a live card that shows its current state, explains exactly what clicking changes, and calls out the relevant privacy or scope guardrail. The aircraft-grade copy is wired to the same settings that drive the switches: MEMORY reports your actual turn/time depth and whether cross-app memory or cursor capture is on; VISION distinguishes **ON**, **OFF**, **NEEDS PERMISSION**, and **AUTO-MUTED**; AUTO reports its current word threshold and what happens to Raw; SUGGEST spells out the one-addition rule and Gear 1 polish-only override. The card lives in a click-through tooltip window above the HUD, so reading it never steals keyboard focus or blocks a click, and VoiceOver knows the same explanation for each switch.

<p align="center">
  <img src="assets/ui-9-cockpit-tooltip.png" alt="Cockpit tooltip — hovering MEMORY shows its live ON state, current 40-turn/3-hour depth, workspace scoping, cursor capture, and click action" width="100%" />
</p>

### Dictator Moves Out of Your Way

Dictator no longer always pops up dead center. When a HUD presentation starts, it samples the focused window's on-screen bounds and puts the HUD on the opposite side of that target's display:

- **Window on the right half** → HUD hugs the display's left edge.
- **Window on the left half** → HUD hugs the display's right edge.
- **Dead-center, nearly full-width, or no usable bounds** → keeps the familiar centered placement.
- **Multi-display** → the window's display (the one showing most of it) is used, including displays with negative coordinates. The HUD stays inside that display's usable frame, so menu bar and Dock are respected.

The position is sampled once when the HUD opens and reused for listening, streaming, refinement, and the final cards, so the HUD does not hop around as it resizes. It reads window geometry only (no extra permission and nothing persisted). This is deliberately a simple side-of-window heuristic, not text-collision detection: a wide window (90%+ of the display) or one positioned almost dead-center can still overlap part of the HUD. For other off-center windows, the HUD chooses the far edge opposite the window's center.

---

## Quick Start (macOS 14+ on Apple Silicon)

### 1. Build & Install

Requires **macOS 14.0+** on Apple Silicon (`M1` / `M2` / `M3` / `M4`) and **Xcode 15.4+** (Swift 5.9+ / Metal).

```bash
git clone https://github.com/JordiPosthumus/Dictator.git
cd Dictator
./scripts/build.sh
cp -R Dictator.app /Applications/
open /Applications/Dictator.app
```

> **Sharing the `.app` directly with friends?** Because `build.sh` signs locally with an ad-hoc developer signature (`codesign --sign -`), anyone copying a prebuilt `Dictator.app` over AirDrop or zip can clear macOS Gatekeeper quarantine once with:
> ```bash
> xattr -cr /Applications/Dictator.app
> ```

### 2. Minimal, Non-Scary Permissions

Dictator deliberately avoids asking for full-system macOS Accessibility control:
- **Microphone** *(required)* — captures audio locally only while you hold your recording key.
- **Input Monitoring** *(recommended)* — read-only key listener (`CGPreflightListenEventAccess`) so holding **Right `⌘`** and double-tapping **`⌘⌘`** work across every app without granting system-wide UI control.
- **Screen Recording** *(optional)* — only requested if you enable **`VISION`** (`ALLOW 📷`).

### 3. Connect Your Local (or Remote) Brain

Open **Dictator Dashboard → Stargate Brain → Tuning**:
1. Pick a **1-click Preset** (or enter any OpenAI-compatible `/v1` URL):
   - `Local Stargate / vLLM` → `http://127.0.0.1:30000/v1` *(default)*
   - `Local Ollama` → `http://127.0.0.1:11434/v1`
   - `Local LM Studio` → `http://127.0.0.1:1234/v1`
   - `Local mlx_lm.server` → `http://127.0.0.1:8080/v1`
   - `OpenRouter` / `OpenAI` → `https://...` + optional API Key (stored strictly in **macOS Keychain**)
2. Select a specific model from live `/v1/models` discovery — or pick **`✦ Rotate Heavy Models`** and let Dictator’s **Flight Log Scorecard** track which model wins your highest acceptance rate and fastest latency.

---

## Security & Privacy Architecture

- **Zero Cloud Audio:** Microphone audio is processed in-memory by `mlx-swift` Metal and never uploaded anywhere.
- **Deterministic Pre-Flight `SecretScrubber`:** Redacts API keys (`sk-...`, `ghp_...`, `github_pat_...`, AWS `AKIA...`, Slack `xox...`), Bearer tokens, `password=` assignments, and PEM private keys *before* any prompt, KV cache block, or Flight Log entry is assembled.
- **In-Memory Prompt Inspector:** **Dictator Input** is read-only and reflects the current run only. The window JPEG stays in RAM for that run and is never persisted to preferences or Flight Logs.
- **Transport Guard:** Loopback (`127.0.0.1`, `localhost`) and private LAN (`192.168.*`, `10.*`, `100.*`, `172.16–31.*`, `.local`) allow local HTTP; all public remote hosts enforce **HTTPS**.
- **Spotlight-Excluded `0600` Local Storage:** Local state lives under `~/Library/Application Support/Dictator.noindex/` (`0700` directory, `0600` files) and honors a 1-click **Purge Log & Context** button.

---

## Running Tests

```bash
xcodebuild -scheme Dictator -destination 'platform=macOS,arch=arm64' test
```

---

## Credits & License

**Dictator** is an independent evolution built upon the open-source [AudioWhisper](https://github.com/mazdak/AudioWhisper) foundation created by [mazdak](https://github.com/mazdak) and contributors, paired with Apple’s [mlx-swift](https://github.com/ml-explore/mlx-swift), [HotKey](https://github.com/soffes/HotKey), NVIDIA’s Parakeet speech architecture, and the Apple SF Symbols `brain` glyph. See [CREDITS.md](CREDITS.md) for full model and library attributions.

Released under the [MIT License](LICENSE).
