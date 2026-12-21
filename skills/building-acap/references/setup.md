# Set up

## Contents

- [Makefile under the project root](#makefile-for-outputting-eap-files) — drives the Docker build
- [Dockerfile](#baseline-dockerfile-multi-stage) — cross-compiles and packages the `.eap`
- [Packaging extra files into the eap](#packaging-extra-files-into-the-eap) — test binaries,
  models, labels (`acap-build -a`)
- [app/Makefile](#appmakefile--compiling-the-application) — compiles the app itself (C and C++)
- [Adapting an existing project](#adapting-an-existing-project) — bringing a reused folder's build
  files in line with the above, keeping its `appName` and SDK version, and on ACAP 12 its `vendorId`

## Makefile for outputting eap files

`VERSION` is the ACAP SDK version you asked the user for at setup; its major must match
`compatibleOsVersions.max` in `manifest.json` (and `min` on SDK 12 — on SDK 13 `min` is left out;
see SKILL.md, *Manifest file*).

> Recipe lines in every Makefile below must be indented with a **TAB**, not spaces. `make` reports
> a space-indented recipe as `*** missing separator.  Stop.`, which says nothing about indentation
> — so check this first if a copied Makefile refuses to run at all.

```makefile
# VERSION is the ACAP SDK version chosen at setup. Keep the comment on its own
# line: make keeps the spaces between a value and a trailing `#`, so writing
# `VERSION ?= 12.11.0   # ...` puts those spaces inside VERSION itself.
ARCH        ?= aarch64
VERSION     ?= 12.11.0
OUTPUT_DIR  := build

.PHONY: build clean

build:
	DOCKER_BUILDKIT=1 docker build \
	  --build-arg ARCH=$(ARCH) \
	  --build-arg VERSION=$(VERSION) \
	  --target export \
	  --output type=local,dest=$(OUTPUT_DIR) \
	  .

clean:
	rm -rf $(OUTPUT_DIR)
```

## Baseline Dockerfile (Multi stage)

```dockerfile
ARG ARCH=aarch64
ARG VERSION=12.11.0
ARG REPO=axisecp

FROM ${REPO}/acap-native-sdk:${VERSION}-${ARCH} AS builder
COPY app /opt/app/
WORKDIR /opt/app
RUN . /opt/axis/acapsdk/environment-setup* && acap-build ./

# Export the build output with no unnecessary layer left. This copies the whole
# app directory, so `build/` ends up holding the sources and `package.conf`
# beside the `.eap` — glob `build/*.eap` rather than assuming it is alone there.
FROM scratch AS export
COPY --from=builder /opt/app/* /
```

On an Apple Silicon host every build ends with
`InvalidBaseImagePlatform: ... was pulled with platform "linux/amd64", expected "linux/arm64"`.
The SDK image is amd64-only and runs under emulation; the cross-compiler still emits a genuine
`aarch64` binary. Expected, and there is nothing to fix.

## Packaging extra files into the eap

By default `acap-build ./` packages the application binary named in `manifest.json`, plus an
`html/` folder if there is one (the settings page, see [web-ui.md](web-ui.md)), and nothing else. Anything additional — **test binaries, model files, label files, fonts** — goes in with
the repeatable **`-a`** flag. It's the single answer to "how do I get this file onto the device",
so reach for it rather than inventing a download step or copying files to `/tmp` by hand:

```dockerfile
RUN . /opt/axis/acapsdk/environment-setup* && \
    acap-build ./ -a test_capture \
                  -a models/yolov5s.tflite \
                  -a models/labels.txt
```

- `-a` may be given many times, and its argument may be a path into a subdirectory.
- Paths are relative to the app directory, and the file lands at the same relative path inside
  the installed app — so the app can open `models/labels.txt` relative to its own directory.
- `acap-build` only **packages**; it does not build. A test binary must also be produced by
  `app/Makefile`, so add it to the `all` target (see below) or it silently won't exist.

This is why test binaries are run from the installed package rather than scp'd to the device:
same packaging, same paths, same layout as the real app.

## app/Makefile — compiling the application

Extract `appName` from `manifest.json` with `jq` so the binary name can never drift from the
manifest — a mismatch there is one of the most common causes of an app that installs but won't
start.

The file holding `main()` is always **`main.c`** (or `main.cc`), never `<appName>.c`. What has to
carry the app's name is the *binary*, and `$(PROG)` supplies that at link time, so the source
filename is free to be a constant. That keeps a rename confined to `manifest.json` instead of also
touching a filename, an `#include`, and every `SRCS` line that mentions it.

### C

```makefile
PROG      = $(shell jq -r '.acapPackageConf.setup.appName' manifest.json)
SRCS      = main.c
DEBUG_DIR = debug

PKGS  = gio-2.0 gio-unix-2.0 vdostream

CFLAGS += -Wall -Wextra -Wformat=2 -Wpointer-arith \
          -Wbad-function-cast -Wstrict-prototypes -Wmissing-prototypes -Werror
CFLAGS += $(shell PKG_CONFIG_PATH=$(PKG_CONFIG_PATH) pkg-config --cflags $(PKGS))
LDLIBS += $(shell PKG_CONFIG_PATH=$(PKG_CONFIG_PATH) pkg-config --libs $(PKGS))

all: $(PROG)

$(PROG): $(SRCS)
	install -d $(DEBUG_DIR)
	$(CC) $^ $(CFLAGS) $(LIBS) $(LDFLAGS) $(LDLIBS) -o $(DEBUG_DIR)/$@
	cp $(DEBUG_DIR)/$@ .
	$(STRIP) $@

clean:
	rm -rf $(PROG) *.o *.eap* *_LICENSE.txt package.conf* param.conf tmp* $(DEBUG_DIR)
```

### C++

The ACAP libraries are C, but the application can be C++ — and projects often specify it. Two
things change beyond `CC` → `CXX`:

- **Drop `-Wbad-function-cast`, `-Wstrict-prototypes` and `-Wmissing-prototypes`.** These are
  C-only options; a C++ compiler warns that they don't apply, and with `-Werror` that warning
  ends the build. It reads like a broken toolchain, but it's just three flags.
- **List the sources explicitly.** `SRCS = main.c` only works for a single-file app. Once the
  code is split into feature modules, and once there are test binaries linking a subset of them,
  compile to objects and link each binary from the objects it needs.

```makefile
PROG      = $(shell jq -r '.acapPackageConf.setup.appName' manifest.json)
SRCS      = main.cc capture.cc detector.cc overlay.cc
OBJS      = $(SRCS:.cc=.o)
TESTS     = test_capture test_detect
DEBUG_DIR = debug

PKGS = gio-2.0 gio-unix-2.0 liblarod vdostream axoverlay2

# Note: no -Wbad-function-cast / -Wstrict-prototypes / -Wmissing-prototypes here.
CXXFLAGS += -Wall -Wextra -Wformat=2 -Wpointer-arith -Werror
CXXFLAGS += $(shell PKG_CONFIG_PATH=$(PKG_CONFIG_PATH) pkg-config --cflags $(PKGS))
LDLIBS   += $(shell PKG_CONFIG_PATH=$(PKG_CONFIG_PATH) pkg-config --libs $(PKGS))

# Test binaries must be built here; acap-build -a only packages what already exists.
all: $(PROG) $(TESTS)

$(PROG): $(OBJS)
	install -d $(DEBUG_DIR)
	$(CXX) $^ $(CXXFLAGS) $(LDFLAGS) $(LDLIBS) -o $(DEBUG_DIR)/$@
	cp $(DEBUG_DIR)/$@ .
	$(STRIP) $@

test_capture: test_capture.o capture.o
	$(CXX) $^ $(CXXFLAGS) $(LDFLAGS) $(LDLIBS) -o $@

test_detect: test_detect.o detector.o
	$(CXX) $^ $(CXXFLAGS) $(LDFLAGS) $(LDLIBS) -o $@

clean:
	rm -rf $(PROG) $(TESTS) *.o *.eap* *_LICENSE.txt package.conf* param.conf tmp* $(DEBUG_DIR)
```

### PKGS and pkg-config

Every API reference in this skill lists a `PKGS =` line; this is what to do with it. The
`PKG_CONFIG_PATH` must be passed through explicitly — the SDK environment sets it to the
cross-compilation sysroot, and if `make` doesn't forward it, `pkg-config` silently resolves
against the build host instead and you get header-not-found or link errors that look like a
missing SDK.

```makefile
PKGS = gio-2.0 gio-unix-2.0 liblarod vdostream
CXXFLAGS += $(shell PKG_CONFIG_PATH=$(PKG_CONFIG_PATH) pkg-config --cflags $(PKGS))
LDLIBS   += $(shell PKG_CONFIG_PATH=$(PKG_CONFIG_PATH) pkg-config --libs $(PKGS))
```

List only what the code actually includes. A Hello World skeleton needs **no** packages at all —
syslog is in libc — so leave `PKGS` empty rather than carrying `vdostream` from the template into
an app that doesn't capture video yet, in the same spirit as not declaring unused manifest
resources. With `PKGS` empty, `pkg-config` prints `Please specify at least one package name on the
command line.` on every build; it's harmless and the build still succeeds, but wrap the calls if
you'd rather keep the log clean:

```makefile
CFLAGS += $(if $(PKGS),$(shell PKG_CONFIG_PATH=$(PKG_CONFIG_PATH) pkg-config --cflags $(PKGS)))
LDLIBS += $(if $(PKGS),$(shell PKG_CONFIG_PATH=$(PKG_CONFIG_PATH) pkg-config --libs $(PKGS)))
```

## Adapting an existing project

When the user reuses the current folder instead of starting new, the templates above are the
**target shape**, not files to paste over what is there. Compare each file with its template and
change only what differs in a way that matters to the build. Three values come from the existing
files and are carried over unchanged, whatever the templates say (one ACAP 13 exception):

| Value | Read it from | Write it to |
|---|---|---|
| `appName` | `app/manifest.json` → `acapPackageConf.setup.appName` | nowhere — `app/Makefile` derives `PROG` from it |
| `vendorId` | `app/manifest.json` → `acapPackageConf.setup.vendorId` | ACAP 12: nowhere — leave it. ACAP 13: replace it with `bash scripts/get_vendor_id.sh` output (SKILL.md, *vendorId: ACAP 12 vs 13*) |
| SDK version | root `Makefile` `VERSION`, else `Dockerfile` `ARG VERSION` / the `FROM ...:<VERSION>-<ARCH>` tag | `VERSION` in both the root `Makefile` and the `Dockerfile` |

Many existing projects start from an `acap-native-sdk-examples` example, whose Dockerfile builds
in a single stage and is meant to be used with `docker build` + `docker cp`. Those are the usual
differences to fix.

### Root Makefile

- Missing, or driving `docker build`/`docker cp` by hand → write the
  [template](#makefile-for-outputting-eap-files) with the existing `VERSION`.
- Present with other targets → keep them; make sure `build` exports to `build/` through the
  `export` stage, and that `ARCH`/`VERSION` are passed as `--build-arg`.
- Recipes indented with spaces → TABs (`missing separator`).

### Dockerfile

- Single stage → split into `builder` + `export` as in the
  [baseline](#baseline-dockerfile-multi-stage). Without the `FROM scratch AS export` stage,
  `make build` has nothing to copy out and `build/` stays empty.
- `ARG VERSION` / `ARG ARCH` present and used in the `FROM` tag, with `VERSION` equal to the root
  Makefile's.
- **Keep every existing `-a` flag** on `acap-build` (models, labels, test binaries) — dropping one
  builds cleanly and then fails at runtime when the file isn't on the device.
- Extra build steps the app needs (fetching a model, building a third-party library) stay in the
  `builder` stage, before `acap-build`.

### app/Makefile

- `PROG` hard-coded → `$(shell jq -r '.acapPackageConf.setup.appName' manifest.json)`. Check the
  hard-coded value first: if it differs from the manifest, that mismatch is a bug the user should
  hear about, and the manifest wins.
- `pkg-config` called without `PKG_CONFIG_PATH=$(PKG_CONFIG_PATH)` → add it (see
  [PKGS and pkg-config](#pkgs-and-pkg-config)).
- C++ sources with the C-only warning flags under `-Werror` → drop those three flags.
- Test binaries packaged with `-a` but not built by `all` → add them to `all`.
- Don't rename sources to `main.c` / `main.cc`. That convention is for new projects; in an
  existing one the rename touches files the build doesn't need touched.

### Other files

- **`app/LICENSE`** missing → write one; `acap-build` refuses to package without it.
- **`manifest.json`**: change it only where it blocks the build — an empty `"resources": {}`,
  `compatibleOsVersions` without `max`, a major that disagrees with the SDK `VERSION`, or — on SDK
  13 — a `min` below the SDK's minimum AXIS OS version (remove `min`; `acap-build` fills it in).
  Tell the user it changed: the app now needs at least that AXIS OS version.
  Never touch `appName`, nor `vendorId` except the ACAP 13 replacement above. A `schemaVersion` of `1.x` is a different schema family,
  not a typo: tell the user rather than migrating it yourself.
- **`.env`** is the user's. Don't read, create or move it, even if the existing layout keeps
  device settings somewhere else.
