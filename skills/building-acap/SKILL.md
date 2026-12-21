---
name: building-acap
description: >
  Develop ACAP (Axis Camera Application Platform) applications using the ACAP Native SDK. Use when implementing, testing, and reviewing applications running on Axis devices, and when helping developers understand ACAP development.
version: 0.1.0
license: MIT
---

# Building ACAP apps

## Overview

Creating design docs with developers, planning the implementation, implementing, testing, and reviewing features, and deploying applications.

### Reference Documents
- [ACAP Native SDK Manuals](https://developer.axis.com/acap/)
- [ACAP Native SDK Examples](https://github.com/AxisCommunications/acap-native-sdk-examples/tree/main)

## When to use

- Setup a project, including preparations of manifest.json, Dockerfile, and so on.
- Building applications
  - Using ACAP SDK libraries (Edge Storage, Event, License Key, Overlay (Axoverlay2), Bounding Box, Parameter, Serial, Video Capture (VDO), Machine Learning (Larod), Device Data Hub)
  - Adding a settings page (web UI) to the app
- Deploying applications

## Workflow: skeleton first, then features

Before any feature code runs on the device, it has to survive a long, failure-prone toolchain: Docker cross-compilation → `.eap` packaging → upload/install on the device → start → run over SSH. Each link breaks for its own environmental reasons — wrong `ARCH`, a missing `manifest.json` user group, SSH or digest auth not configured, an incompatible OS version.
If you write the feature first and it won't install or start, you cannot tell whether the fault is in your code or in the environment, and you end up debugging both at once.

So build in two phases, and don't merge them:

**Phase 1 — Set up the environment with a walking skeleton.** Stand up a minimal app that only
logs `"Hello World"` and drive it through the pipeline: build → package `.eap` → install → start
→ confirm the log shows `"Hello World"`. The point isn't just a smoke test: installing the
skeleton registers the app on the device, which is what lets you run test binaries from the
installed package over SSH (`run.sh`) during Phase 2. So this step both proves the environment end-to-end and makes it
ready for iterative development. Follow [Set up a project](#set-up-a-project) and check every box
in [Setup Verification](#setup-verification). It starts by asking whether this is a **new
project** or the **existing folder** is reused — for an existing folder the app's own code stands
in for the Hello World app, and only the build files are brought in line.

**Phase 2 — Feature implementation.** Only once the skeleton is verified, implement features
incrementally against a known-good environment. Follow [Building Process](#building-process).

The most common mistake is skipping Phase 1 and starting on the feature directly. Even when the
user asks straight for a feature, if the project has no verified skeleton yet, do Phase 1 first —
it takes minutes and saves you from attributing an environment failure to your feature code.
The one time it's fine to skip is when a skeleton has already been installed and verified on the
device in this project; then go straight to Phase 2.

## Available scripts

**Run them with `bash`, from the project root.** Both halves matter, and each fails in a way that
points somewhere else:

- **`bash <script>`, not the script directly.** They are not all marked executable, so calling one
  directly gives `permission denied` — which reads like a device problem but isn't.
- **cwd must be the project root**, since each script sources the device credentials from `./.env`
  and reads the `.eap` by relative path. `.env missing` usually means cwd drifted, not that
  anything is wrong with the device. If the file genuinely doesn't exist yet, ask the user to
  create it (see `README`) rather than creating or editing it yourself.

- **`scripts/check_env.sh`** -- Check that `./.env` exists and that `DEVICE`, `WEB_USER`,
  `WEB_PASS`, `SSH_PASS` are set. Prints names only, never values. Run before Step 0.
  - Exit: `0` ready, `1` `.env` missing, `2` variables empty
- **`scripts/get_vendor_id.sh`** -- ACAP 13 only. Print the vendorId the device's Developer Mode
  accepts, read from `http://<DEVICE>/local/developer_mode/index.html`.
  See [vendorId: ACAP 12 vs 13](#vendorid-acap-12-vs-13).
  - Exit: `0` vendorId on stdout, `2` page unreachable (Developer Mode not set up),
    `3` no vendorId in the page, `4` credentials refused
- **`scripts/deploy.sh`** -- Deploy the app (eap file) to the device
  - Arguments:
    - A eap filename (.eap)
  - Exit: `0` installed, `1` usage / `.env` / file missing, `2` device unreachable, `3` HTTP
    status not 200 (`401`/`403`: credentials — ask the user to check `.env`), `4` the device
    refused the package with `Error: <code>` (e.g. `Error: 27`, below). Trust the exit status:
    don't go on to start or SSH after a non-zero one.
- **`scripts/setup_ssh.sh`** -- Set the password of the app's dedicated SSH user (`acap-<appName>`),
  so `run.sh` can log in. Run once after the first install.
  - Arguments:
    - `appName`
- **`scripts/control.sh`** -- Start, Stop, Restart, or Remove the app
  - Arguments:
    - `appName`
    - `start|stop|restart|remove`
- **`scripts/check_ssh.sh`** -- Log in over SSH as `acap-<appName>` and list the installed package
  directory into the `output` file, without running any binary. Used for the existing-folder SSH
  check, where the app's own binary doesn't exit.
  - Arguments:
    - `appName`
- **`scripts/run.sh`** -- Run a test binary that's packaged into the installed app, over SSH; the output is saved to the `output` file in text or binary dependent on it. Build and install the eap first (`make build` + `deploy.sh`); this script only runs.
  - Arguments:
    - `appName` (the installed app that packages the test binary)
    - the test binary name (inside the installed package)
    - **-a "args"**: Optional. for passing additional arguments to the test binary
- **`scripts/view_log.sh`** -- View the log by the executable
  - Arguments:
    - `binary-name`: appName or test binary name

### Deploy/install traps

These cost real time and none of them announce themselves clearly:

- **`deploy.sh` resets the app's log.** Always go **deploy → run → read log**. Slipping a deploy
  in between running something and reading its log throws away exactly the output you wanted.
- **Don't `control.sh remove` between iterations — install over the top.** Removing the app
  deletes its dedicated SSH user *and that user's password*, so the user has to go back into the
  device UI and set a password again before you can run anything over SSH. Overwrite-install
  keeps it. Reserve `remove` for when you genuinely want a clean slate.
- **Upload failing with `Error: 27` means the `vendorId` doesn't match** the installed app of the
  same `appName`. The device refuses the swap. Keep `vendorId` fixed for the life of the project
  — that stability is what makes overwrite-install (and therefore the surviving SSH user)
  possible. On ACAP 13 it must also equal the Developer Mode vendorId, or the unsigned app is
  refused outright.

## Set up a project

**Phase 1 — the walking skeleton.** Complete this and pass Setup Verification before writing any
feature code (see [Workflow](#workflow-skeleton-first-then-features)).

### Before Step 0 — check `.env`

Run `bash scripts/check_env.sh` from the project root before anything else. Every device step
depends on `.env`, and finding it missing after the build is wasted work.

- Exit `1` (missing) or `2` (empty variables): stop and ask the user to create or fill `.env`
  (see `README`). Don't create, read or edit it yourself.

### Step 0 — New project, or reuse the current folder?

**Ask the user this first, before reading or generating anything else.** The two answers take
different paths, and the main difference is where `appName` and the SDK version come from:

| Choice | `appName` / `vendorId` / SDK version | What you do to the folder | Then |
|---|---|---|---|
| **New project** | `appName` and SDK version asked from the user; `vendorId` per [ACAP 12 vs 13](#vendorid-acap-12-vs-13) | Generate everything from the templates | [New project](#new-project) |
| **Reuse the existing folder** (cwd) | **Kept as they are** in the existing files — never asked, never changed. Sole exception: `vendorId` on ACAP 13 | Inspect, then adapt only the build files to [references/setup.md](references/setup.md) | [Existing folder](#existing-folder) |

Both paths end in the same device check: [Install and verify on the device](#install-and-verify-on-the-device).

Two values are fixed here and then never change. Each is free to pick for a new project and
expensive to revise once the app is installed — which is also why the existing path must keep them:

| Value | Where it lands | Cost of changing it later |
|---|---|---|
| `appName` | `manifest.json`, the built binary, `/usr/local/packages/<appName>/`, and the SSH user `acap-<appName>` — but *not* any source filename | A full reinstall: the old app's SSH user is stranded on the device and `bash scripts/setup_ssh.sh <appName>` has to run again |
| `vendorId` | `manifest.json` | Overwrite-install of the same `appName` stops with `Error: 27` |

### vendorId: ACAP 12 vs 13

AXIS OS 13 installs an unsigned app only if its `vendorId` equals the one the device's
**Developer Mode** app was issued for, so on 13 the value comes from the device, not from the user.
Branch on the SDK major (new project: the version the user gave; existing folder: `VERSION`):

| SDK major | New project | Existing folder |
|---|---|---|
| **12** | The user's vendorId, or the dummy `"0123456ABC"` | Keep the existing value |
| **13** | Output of `bash scripts/get_vendor_id.sh` | Replace the existing value with the script's output, and tell the user old → new |

Run the script **before writing or changing `manifest.json`**. On failure, stop setup:

- Exit `2` (page unreachable): Developer Mode is not set up. Tell the user to set it up
  ([guide](https://developer.axis.com/acap/get-started/set-up-developer-environment/set-up-device-advanced/#developer-mode))
  and to tell you when done. **Do not take part in Developer Mode setup** — don't request,
  download, install or remove the Developer Mode app, and don't fill in a dummy vendorId instead.
- Exit `4`: credentials refused — ask the user to check `.env`.
- Exit `3`: report it with the URL; don't guess a value.

Uninstalling the Developer Mode app removes every unsigned app and their `acap-<appName>` SSH
users, so after the user reinstalls it, Phase 1 starts again from the install step.

### New project

- Ask the user for `appName` if they haven't given one. ASCII letters, digits and underscore `_` only.
- Ask the user for the target **ACAP SDK version** (e.g. `12.11.0`). It feeds three places: the
  build `VERSION` (Makefile/Dockerfile), the manifest `compatibleOsVersions` (its major), and the
  [vendorId branch](#vendorid-acap-12-vs-13).
- Settle `vendorId` per [ACAP 12 vs 13](#vendorid-acap-12-vs-13) — on 13, run
  `bash scripts/get_vendor_id.sh` now, before any file is generated.
- Generate a minimal manifest.json unless the manifest file exists, asking the user which ACAP libraries it will use among vdo, storage, and overlay. Use the known-good minimal template in [Manifest file](#manifest-file-manifestjson) (`schemaVersion` 2.1.0, `vendorId`, and `compatibleOsVersions` per the SDK major — see its field note) so the first build isn't blocked by manifest defaults.
- Generate Makefile and Dockerfile with `VERSION` set to the SDK version the user gave: See [references/setup.md](references/setup.md)
- **Write `app/LICENSE`.** `acap-build` refuses to package without it — it stops with
  `Could not find a readable LICENSE file`, after the compile has already succeeded, so it reads
  like a packaging bug rather than a missing file. Any license text will do for local development.
- Build the app that just says 'Hello World', producing the `.eap`. Write the message to **both
  syslog and stdout** — the two verification steps below read different channels, and an app that
  only calls `syslog()` passes the log check and then leaves `output` empty forever:

  ```c
  openlog("<appName>", LOG_PID, LOG_USER);
  syslog(LOG_INFO, "Hello World");   // read by view_log.sh
  printf("Hello World\n");           // captured into `output` by run.sh
  ```
- Continue with [Install and verify on the device](#install-and-verify-on-the-device), using
  `<appName>` as the SSH check binary.

### Existing folder

The app's own code is the skeleton here: you prove the toolchain on what already exists, without
writing a Hello World over it. The job is to make the **build files** match
[references/setup.md](references/setup.md) and nothing more.

1. **Read the identity values from the files — don't ask for them.**
   - `appName` and `vendorId`: `acapPackageConf.setup` in `app/manifest.json`.
   - SDK version: `VERSION` in the existing root `Makefile` / `ARG VERSION` in the `Dockerfile`
     (`FROM ...acap-native-sdk:<VERSION>-<ARCH>`).
   - **ACAP 13** (SDK major 13): replace `vendorId` with the output of
     `bash scripts/get_vendor_id.sh` — see [ACAP 12 vs 13](#vendorid-acap-12-vs-13). ACAP 12: keep it.
   - Ask the user only when a value is genuinely missing (no manifest, no SDK version anywhere), or
     when the sources disagree (Makefile and Dockerfile pin different versions, or the SDK major
     doesn't match `compatibleOsVersions`) — and then ask which one to keep, not for a new value.
   - No `manifest.json` at all means this is not an ACAP project yet. Tell the user and offer the
     new-project path instead of inventing one.
2. **Inspect the structure** and compare it with [Project Structure](#project-structure): where
   the manifest and sources live, C or C++, which files the app needs at runtime (models, labels,
   fonts), any test binaries, and the `PKGS` the sources actually include.
3. **Adapt the build files** following
   [references/setup.md — Adapting an existing project](references/setup.md#adapting-an-existing-project).
   Keep the existing `appName` and SDK `VERSION` exactly, and on ACAP 12 the `vendorId` too (on
   ACAP 13 it was already replaced in step 1). Leave the sources and
   `manifest.json` resource declarations alone unless the build fails on them. If the layout
   itself differs (no `app/` directory, sources at the root), ask before moving files.
4. **Tell the user what you changed**, file by file, in a few lines — they own this code.
5. Build with `make build`. Fix only what blocks the build; if the failure is in the app's own
   code rather than the build files, report it to the user instead of rewriting their code.
6. Continue with [Install and verify on the device](#install-and-verify-on-the-device), taking the
   existing-folder branch at the log and SSH steps.

### Install and verify on the device

Both paths finish here. The log and SSH steps differ by path, because an existing app's own
binary usually runs a main loop and never returns — run over SSH, it would hang `run.sh` and
compete with the instance the device already started.

- Install the eap with `bash scripts/deploy.sh`. **Installing the app creates a dedicated SSH user
  for it on the device, named `acap-<appName>`** — this is exactly why the skeleton has to be
  installed before any SSH testing is possible, and why `appName` is fixed up front.
- Start the app and check its log using `bash scripts/view_log.sh <appName>`. This goes over HTTP
  and needs no SSH yet, so it verifies the build/install/start path on its own.
  - **New project**: the log shows 'Hello World'.
  - **Existing folder**: the log shows the app's own startup lines, with no crash or restart loop.
  - If it fails, tell the user to look at `README` and check device access. If the issue is not
    device access, investigate what is wrong or missing based on the messages.
- Set SSH password by using `bash scripts/setup_ssh.sh <appName>`. If some error happens, inform the user instead of investigating it. Just ask the user to confirm the contents of `.env` are correct — `DEVICE`, `WEB_USER`/`WEB_PASS`, `SSH_PASS`. DO NOT touch `.env`.
  - If the issue remains, ask the user to confirm on the device that the SSH user `acap-<appName>` was created. If not, ask the user make sure that **Developer Mode** is configured correctly.
- Once SSH password is set successfully, verify SSH access. When this passes, the project
  environment is ready for development and testing.
  - **New project**: run the installed binary over SSH with `bash scripts/run.sh <appName> <appName>`
    and check that the `output` file contains 'Hello World'.
    - An **empty `output` with exit status 0** means the binary ran but wrote nothing to stdout —
      look for a `printf`, not for an SSH fault. Confirm it really ran by checking that
      `bash scripts/view_log.sh <appName>` gained a fresh syslog line; if it did, SSH is fine.
  - **Existing folder**: run `bash scripts/check_ssh.sh <appName>` and check that the `output` file
    lists the installed package, including the `<appName>` binary. This proves login as
    `acap-<appName>` and the install location without running the app's binary; running a
    binary over SSH is first exercised by the first test binary in Phase 2.

### Project Structure

```
project-root/
├── Dockerfile
├── Makefile               <- For build
├── .env                   <- Device credentials. The user's file — never read or write it
└── app/
    ├── manifest.json
    ├── Makefile           <- For compiling C/C++ applications
    ├── LICENSE            <- License information including third party libraries
    ├── main.c             <- holds main(); always this name (.cc for C++), never <appName>.c
    ├── <feature>.c        <- app-dependent: individual modules/features
    ├── test_<feature>.c   <- app-dependent: test binaries (needs acap-build -a)
    ├── models/            <- app-dependent: model + labels (needs acap-build -a)
    └── html/              <- app-dependent: settings page, served at /local/<appName>/
                              (packaged automatically, no -a; see references/web-ui.md)
```

The app-dependent entries arrive with the feature that needs them. `acap-build` packages only the
app binary, so each also needs an `-a` flag — and test binaries need building as well, via the
`all` target of `app/Makefile`. See [references/setup.md](references/setup.md).

Note the split between the two names: the **binary** is `<appName>` and must match the manifest,
while the **source holding `main()`** is always `main.c`. `app/Makefile` links `main.c` into
`$(PROG)`, which it reads from `manifest.json` with `jq`, so the app's name lives in exactly one
place and renaming it never touches a filename.

### Setup Verification

This is the gate between Phase 1 and Phase 2. Do not begin feature implementation until every box
is checked — an unchecked box means the environment, not your future feature, is the unknown.

- [ ] EAP file (.eap) generated by building the app successfully
- [ ] Install the app successfully
- [ ] Start the app successfully and see its log via `bash scripts/view_log.sh <appName>` (syslog) —
      "Hello World" for a new project; the app's own startup lines, with no crash loop, for an existing folder
- [ ] Verify SSH access — **new project**: run the app's binary from the installed package
      (`bash scripts/run.sh <appName> <appName>`) and find "Hello World" in the `output` file (stdout);
      **existing folder**: `bash scripts/check_ssh.sh <appName>` lists the installed package,
      including the `<appName>` binary, in the `output` file

## Building Process

**Phase 2 — feature implementation.** Only reach here once the walking skeleton has passed
[Setup Verification](#setup-verification) on the device.

### Writing application overview

- Writing source codes
- Writing Makefile
- Writing manifest.json
- Preparing `LICENSE` file

### Build command

Make sure the following points
* The built binary is named `appName` and matches `manifest.json`. The entry-point source stays
  `main.c` / `main.cc`; `app/Makefile` bridges the two via `$(PROG)`.
* Certain APIs (such as Larod and Overlay) require the corresponding resources declarations in `manifest.json`; otherwise, the application will fail to start.

```bash
make build               # aarch64
make ARCH=armv7hf build  # armv7hf
# build: build/<appName>_<version with underscores>_<arch>.eap
#        e.g. build/hello_world_1_0_0_aarch64.eap
```

`deploy.sh` takes that filename literally, so don't type it from memory — `ls build/*.eap` and pass
what's actually there. `build/` also holds the app sources and `package.conf` that the Dockerfile
export copies out alongside the `.eap`, so the glob is the reliable way to pick it out.

### Unit / function testing

Test binaries the same way the app itself runs: build them into the `.eap` alongside the app,
install, and run them on the device from the installed location — not as loose executables copied
to `/tmp`. Exercising the actual installed artifact means you test it in the real deployed layout
on the device, with the same packaging and paths the app uses, rather than a one-off copy.

Flow: add the test binary to the app so `acap-build` packages it into the eap → `make build` →
`bash scripts/deploy.sh` to install → `bash scripts/run.sh <appName> <test-binary>` runs it over
SSH and captures the result in `output`.

Concretely, that takes two changes — one to build the binary, one to package it:

```makefile
all: $(PROG) $(TEST_CAPTURE)      # app/Makefile: acap-build packages, it does not build
```
```dockerfile
RUN . /opt/axis/acapsdk/environment-setup* && acap-build ./ -a test_capture
```

`-a` repeats and takes subdirectory paths, and it's the same mechanism for shipping models,
labels and fonts — see [references/setup.md](references/setup.md).

Two conventions that make the results readable:

- **Results to stdout, diagnostics to stderr/syslog.** `run.sh` collects stdout into `output`, so
  keeping it to just the result means a test can emit binary data (a raw frame, a tensor dump)
  and still be logged normally.
- **Set the syslog ident to the binary's own name** in `openlog()`, not the appName. Then
  `bash scripts/view_log.sh <test-binary>` shows only that binary's log, instead of everything the app has
  ever written interleaved.

For inference and image pre-processing, build a **host-side reference** to check the device
against. The failures there are silent rather than loud — a wrong quantization scale or row-pitch
gives you a running app with wrong output — so a test that only proves "it didn't crash" proves
very little.

### Makefile (app/Makefile)

Templates for both C and C++, the `PKGS`/pkg-config expansion, and how to package extra files
into the `.eap` → [references/setup.md](references/setup.md).

Two things that cost time if you get them wrong: derive `PROG` from `manifest.json` with `jq`
rather than typing the name twice, and if the project is C++, remove the C-only warning options
(`-Wbad-function-cast`, `-Wstrict-prototypes`, `-Wmissing-prototypes`) — under `-Werror` they
break the build.

### Manifest file (manifest.json)

- [Manifest file — getting started](https://developer.axis.com/acap/get-started/create-your-first-acap-application/#manifest-file)
- [Manifest specification (full schema)](https://developer.axis.com/acap/reference/manifest-schemas/general-info/)

Start from this minimal, known-good manifest and change only `appName`, `vendor`, `vendorId`,
and the `compatibleOsVersions` major.
Getting these defaults right up front avoids the two most common time sinks — an outdated
`schemaVersion` and a wrong `compatibleOsVersions`, both of which cause confusing install/build
failures:

```json
{
  "schemaVersion": "2.1.0",
                                 # "resources" goes HERE when the first API needs it —
                                 # a sibling of acapPackageConf, never inside it.
                                 # Omit it entirely while the skeleton declares nothing.
  "acapPackageConf": {
    "setup": {
      "appName": "hello_world",
      "vendor": "My Company",
      "vendorId": "0123456ABC",   # A 10-digit hexadecimal number
      "version": "1.0.0",
      "runMode": "once",
      "compatibleOsVersions": [ { "min": "12", "max": "12" } ]  # list + string; SDK 13: [ { "max": "13" } ]
    }
  }
}
```

Field notes:
- **`schemaVersion`** — use `2.1.0`. Only the **major** actually matters: `acap-build` normalises
  the value to the newest schema of the same major that the SDK ships, then validates against
  *that* one. So the packaged manifest inside the `.eap` reads `2.2.0` on SDK 12.11.x even though
  you wrote `2.1.0` — that is the normaliser, not a corrupted package. Writing `1.3` is a real
  difference, though: it selects the v1 schema family, which behaves differently.
- **`appName`** — must match the built binary exactly. It does *not* name a source file: `main()`
  lives in `main.c` / `main.cc`, and `app/Makefile` derives the binary name from this field.
- **`vendorId`** — a **string of exactly 10 hexadecimal digits**, case sensitive, issued by the
  ACAP Service Portal (schema: `"pattern": "^[A-Fa-f0-9]{10}$"`). A short placeholder like `0`, or
  an unquoted number, fails validation — use a full 10-digit dummy such as `"0123456ABC"` for local
  development on ACAP 12 and set your real ID before distribution. On ACAP 13 there is no dummy:
  use the Developer Mode value ([ACAP 12 vs 13](#vendorid-acap-12-vs-13)). Keep it fixed for the life of the project:
  changing it breaks overwrite-install with `Error: 27`.
- **`compatibleOsVersions`** — a list holding one object, with `max` set to the **SDK major
  version** you asked the user for at setup. `min` depends on that major, because the two SDKs
  check it differently:

  | SDK | Write | Why |
  |---|---|---|
  | `12.11.x` | `{ "min": "12", "max": "12" }` | `acap-build` only *warns* that `min` is below the SDK's minimum AXIS OS version (e.g. `12.11.72`). That warning is expected; leave `min` at `12`. Raising it to the SDK's full version would stop the app installing on every 12.x device older than the SDK. |
  | `13.x` | `{ "max": "13" }` — **omit `min`** | `acap-build` *rejects* a `min` below its minimum AXIS OS version as a hard error (`'min' is set to '13', which is below the SDK's minimum AXIS OS version '13.0.114'`), after the compile has succeeded. `"13"` and `"13.0"` both fail. Omitted, `acap-build` fills in that minimum itself, so the packaged manifest reads `"min": "13.0.114"` on SDK 13.0.0 and stays right when the SDK moves. Don't add `--disable-compatible-os-validation` to keep `"13"`: the app would install on firmware the SDK doesn't support. |

  `max` missing, or a `max` that disagrees with the build `VERSION` major (Makefile/Dockerfile), is
  a frequent cause of install failures — keep the two in sync.
- **`runMode`** — `once` runs the app a single time when started, which suits a Hello World
  skeleton. Other options: `respawn` (kept running) or `never` (not started automatically).

- **`resources`** — leave it out of the skeleton entirely, and add it when the first API needs a
  declaration. The schema makes this the only working choice: `resources` is not in the manifest's
  required list, so omitting it is fine, but it carries `minProperties: 1`, so writing it as an
  empty `{}` fails validation. `acap-build` reports that as
  `{} does not have enough properties` under a 60-line schema dump, after the compile has already
  succeeded — it reads like a toolchain fault rather than a manifest one.

When you do add it, `resources` is a **sibling of `acapPackageConf`, not a key inside it** — that
misplacement is the most common manifest error, and the schema rejects it too. Group settings live
at `resources.linux.user.groups` (not a top-level `linux.user.groups`), D-Bus methods at
`resources.dbus.requiredMethods`, and so on. Each reference file gives only the fragment that
belongs inside `resources`, written from `"resources": {` down, so the first API you add creates
the object and every later one merges into it rather than pasting a second `resources` key. The
table below lists each API's requirement using that full path.

### Available APIs

See the following references (Usage, API specifications, Examples) when using the respective
APIs below. The last column lists what each API requires in `manifest.json` — omitting it is a common reason an app fails to start.

| API | Purpose | Reference | manifest.json requirement |
|---|---|---|---|
| VDO (Video Capture) | Capture frames (H.264/H.265/AV1/JPEG/YUV/RGB) | `references/vdo.md` | `resources.linux.user.groups: ["video"]` |
| Larod | Edge inference & image preprocessing | `references/larod.md` | `resources.linux.user.groups: ["video"]` + `resources.deepLearningProcessor` — only if a job actually runs on the DLPU |
| Event (Axevent) | Event handling (stateless/stateful) | `references/event.md` | none |
| Axoverlay 2 | Overlay custom graphics onto streams — the only option if you need **text** | `references/overlay.md` | `resources.overlay {enabled, required}` (+ `linux.user.groups: ["gpu"]` for GPU rendering) |
| Bounding Box | Fast boxes/polylines for analytics results — geometry only, **cannot draw text** | `references/bbox.md` | `resources.dbus.requiredMethods` (Graphics2/Overlay2) + `resources.linux.user.groups: ["video"]` |
| Parameter (AXParameter) | Parameter management + change callbacks | `references/parameter.md` | `acapPackageConf.configuration.paramConfig[]` |
| Edge Storage (AXStorage) | Read/Write to SD card / NAS | `references/storage.md` | `resources.linux.user.groups: ["storage"]` |
| Serial Port | RS-232/422/485 | `references/serial.md` | `resources.linux.user.groups: ["admin"]` |
| Device Data Hub | Pub/Sub messaging between apps | `references/ddh.md` | `resources.deviceDataHub {enabled, accessControlList}` |
| License Key | Copy protection | `references/key.md` | `acapPackageConf.setup.copyProtection.method: "axis"` + `acapPackageConf.setup.appId` |
| Settings page (Web UI) | App configuration screen at `/local/<appName>/`, static files in `app/html/`, built client-only with Next.js + React | `references/web-ui.md` | `acapPackageConf.configuration.settingPage: "index.html"` |

> The full list of platform APIs (recording search/playback, PTZ, message broker, HIDRAW,
> VAPIX access, bundled open-source libs) is at
> https://developer.axis.com/acap/reference/supported-apis/

## Deploy apps

`bash scripts/deploy.sh <file>.eap`

### Control apps (start, stop, restart, or remove)

`bash scripts/control.sh <appName> start|stop|restart|remove`

## View application logs

`bash scripts/view_log.sh <binary-name>`

## Implementation Rules

### Rule 1: Clearly Structured

Organize the source code into modules by feature. Group related functionality together, and avoid mixing unrelated features in the same file.

### Rule 2: Safe Defaults

New code should default to safe, conservative behavior:

### Rule 3: Rollback-Friendly

Each increment should be independently revertable:

- Additive changes (new files, new functions) are easy to revert
- Modifications to existing code should be minimal and focused
- Changes to `manifest.json` resource declarations should be introduced together with the code that uses them
- Avoid deleting something in one commit and replacing it in the same commit — separate them

## Red Flags

- Writing feature code before a "Hello World" skeleton has been installed, started, and verified on the device (Phase 1 / Setup Verification skipped)
- Changing `appName`, `vendorId` or the SDK version of an existing folder during setup, or asking the user for new ones (exception: `vendorId` on ACAP 13, replaced from `get_vendor_id.sh`)
- Taking part in Developer Mode setup, or inventing a vendorId when `get_vendor_id.sh` fails
- Read .env or .env.* files
- Resolve authentication issue when accessing devices. (Just let the user to resolve it)
- Deploy applications unless explicitly instructed to do so
- More than 300 lines of code written without running tests
- Multiple unrelated changes in a single increment
- "Let me just quickly add this too" scope expansion
- Skipping the test/verify step to move faster
- Build or tests broken between increments
- Large uncommitted changes accumulating
- Building abstractions before the third use case demands it
- Touching files outside the task scope "while I'm here"
- Creating new utility files for one-time operations
- Running the same build/test command twice in a row without any intervening code change
- Trusting a **new measurement** — a pixel readback, a checksum, a custom probe — before checking
  it against a known answer. Draw a filled rectangle of known area and confirm the measurement
  reports it. Uncalibrated instruments don't just fail to help; they start overriding reality
- Dismissing what a **human observed** because your measurement disagrees. Suspect the measurement
  first, especially if you just wrote it. Concluding "the user misread it" on the strength of an
  unverified probe is how a real, reproducible bug gets recorded as nonexistent

## Verification

After completing all increments for a task:

- [ ] The build is clean
- [ ] The feature works end-to-end as specified
- [ ] No uncommitted changes remain
