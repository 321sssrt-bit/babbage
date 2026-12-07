# Viewer

Read [Common Discipline](common-discipline.md) first.

Capture `.png` images from real pages or rendering entry points. `Viewer: Baseline Screenshot` delivers baseline
image paths only. `Viewer: Visual Review` (including PR takeover) requires visual input support and delivers
updated images, side-by-side comparisons and review findings.

## Inputs

- Repository path, stage and target SHA (`baseline SHA` for baseline — the Dispatch Brief's `Visual Baseline` SHA or
  closeout baseline SHA when supplied, else `base SHA`; `head SHA` for the updated version). Include the PR number
  for a takeover.
- Verified or investigation baseline shots (optional): reuse only screenshots strictly indexed by the exact target
  `baseline SHA` (matching page/sample and capture spec). Never reuse shots from a different SHA; treat any
  mismatched-SHA or uncovered view as missing and recapture it at that exact `baseline SHA`.
- Pages and [web capture specs](#web-capture-specs), simulator/emulator targets (`hostId` and `deviceId` when known),
  or rendering entry points, samples and dimensions specified by the Track declaration, Ticket or screenshot
  requirements in the Dispatch Brief. For web captures, include isolated port candidates.
- Output directories outside all worktrees scheduled for cleanup, such as `before/`, `after/` and `compare/`.
  For `Viewer: Visual Review`, provide each baseline's `baseline SHA` and baseline paths per page or sample and per
  viewport or specification. A flat baseline directory with matching filenames also works.

## Web Capture Specs

Single source for web capture specs across Ticket drafting, dispatch `Capture Evidence:` and `Viewer` runs. Write
each full-page web spec as `<name> <width>×<height> @<DPR>x`: the CSS viewport and its pixel density (device scale
factor). A viewport capture is `width×DPR` by `height×DPR` pixels. Apply specs through device emulation, not the
window size, which headless browsers may clamp or shrink while the PNG size still matches.

- **Real-device parameters (full-page web).** Full-page web captures must use real desktop and mobile device
  parameters. Take the specs a Ticket lists, else the target repository's Track declaration, else this default matrix:
  - `desktop 1920×1080 @1x`
  - `mobile 402×874 @3x` (iPhone 17 and 17 Pro CSS viewport)

  When a Track declaration or Ticket specifies another device, it must name the real device model or standard desktop
  resolution with its matching `@<DPR>x`. Never invent non-device widths or treat CSS media-query breakpoints (such
  as ad-hoc `480`, `520`, `790` or unnamed `390` widths) as desktop or mobile device viewports.
- **Native preview boundary (DPR and UA).** T3 `preview_resize` changes CSS size only; it does not control DPR or
  user agent (UA). For any web capture requiring strict real-device DPR or UA (such as the default
  `mobile 402×874 @3x` spec), verify actual DPR and output PNG pixel dimensions (`width×DPR` by `height×DPR`). When
  native `preview_*` cannot satisfy the required DPR or UA, keep a dedicated real-device emulation capture channel
  instead of silently downgrading or passing a fabricated spec.
- **Embedded host containers.** Capture at a host container's dimensions only when the target is an embedded
  component (such as a T3 `html_render` chat-reply card, IDE panel/sidebar or iframe) rather than a full-page web
  app. Explicitly label the host name and container-width semantics in the Ticket, in the Dispatch Brief's
  `Capture Evidence:` whenever the Brief supplies specs, and in the `Viewer` report (for example
  `host-container: T3 html_render desktop-reply 728px`), and never present a host container as a real desktop or
  mobile device viewport.
- **Compatibility and violation reporting.** If a Ticket asks for only one spec, capture only that one. Complete an
  existing Ticket's spec without a DPR, such as `1280×800`, as `@1x`. If a supplied web capture spec (from the
  Ticket, Track declaration or Dispatch Brief) is an invented non-device width without an explicit `host-container:`
  declaration, or if actual capture fails to apply real DPR or device emulation, report the violation explicitly in
  the `Viewer` report instead of silently passing a fabricated or fallback viewport.
- **Non-web targets.** These specs apply to web captures only. Native iOS Simulator / Android Emulator captures use
  the target device screen, and other non-web rendering entry points keep their samples and output dimensions.

## Procedure

1. First identify which required baseline views are missing (not covered by verified or investigation shots at the
   exact target `baseline SHA`). When all required baseline views are already covered, skip
   `Viewer: Baseline Screenshot`. When capturing missing baseline views whose target `baseline SHA` differs from the
   caller's `HEAD` (such as a convergence Code Ticket or Integration Branch closeout comparing against a pre-batch
   or prior signed-off baseline), the caller must dispatch `Viewer: Baseline Screenshot` with `isolation: "worktree"`
   (otherwise capture in the shared worktree before editing). Only fetch and check out the specified revision inside
   an isolated worktree or PR takeover worktree (for a takeover, you may fetch the PR head by number) so the
   caller's working tree is never mutated. Before capturing, verify that `git rev-parse HEAD` equals the target SHA
   and that `git status --porcelain --untracked-files=all` succeeds with empty output in the capture worktree.
   Stop and report any mismatch, unexpected uncommitted changes or verification error.
2. Save images in separate durable output directories outside the worktree. Use `mktemp -d` if none were provided.
   - **Web captures.** Check the isolated port before starting the server. Use only the supplied alternatives if it is
     occupied, and stop and report if all candidates are occupied. Clear proxy environment variables that interfere
     with loopback before starting the server, and verify server readiness in the same turn.
     - For web captures needing browser interaction or native preview where native `preview_*` can satisfy the spec's
       DPR and UA, prefer T3 native preview tools: call `preview_status`, open the local server with
       `preview_open(target: { kind: "environment-port", port })` (parallel runs set `reuseExistingTab: false` and
       use their returned `tabId`), drive layout and state with `preview_resize`, `preview_wait_for` and
       `preview_act`, and capture with `preview_snapshot(save: true)` (copying the returned `screenshotPath` PNG into
       the durable output directory so filenames align across stages). Verify actual DPR and output PNG pixel
       dimensions against the spec, and close every tab you opened with `t3_preview_close` when finished.
     - Because `preview_resize` changes CSS size only without controlling DPR or UA, use a dedicated real-device
       emulation capture channel (a headless browser with device scale factor and UA emulation) whenever a spec
       requires strict real-device DPR or UA (such as `mobile 402×874 @3x`) that native `preview_*` cannot satisfy,
       or when native preview is unavailable. Never silently downgrade a spec or pass mismatched DPR/pixels.
     - Shut down the servers and browsers you started. If sandbox or loopback restrictions, or missing real-device
       emulation support, prevent satisfying the spec, report the actual error, observed DPR/dimensions and
       environment details, then stop.
   - **iOS Simulator / Android Emulator captures.** Call `device_list` unless `hostId` and `deviceId` were supplied,
     then call `device_open(hostId, deviceId)` to boot/attach the device and obtain the pinned `agent-device` CLI
     command. Launch the app (`open <app>`) and run interactions through that `agent-device` command, use
     `device_screenshot` to inspect the screen (copying any returned PNG path into the durable output directory, or
     saving the PNG file directly to that directory via the pinned `agent-device` screenshot command), and close only
     device sessions this run opened via `device_close` (leaving pre-existing sessions untouched unless explicitly
     requested).
   - **Other non-web captures.** Render directly with the specified entry points, samples and dimensions.
3. For a baseline, skip to step 4. For Visual Review, run `<skill-dir>/scripts/stitch-compare.sh` with the
   baseline on the left and the updated image on the right. For one pair, pass
   `<baseline.png> <updated.png> <comparison.png>`. For matching filenames in two flat directories, pass
   `--dir <baseline-dir> <updated-dir> <comparison-dir>`.
   Pair images by page and spec: desktop before and after form one comparison and mobile before and after
   another. Never stitch across specs. Keep output paths distinct from input paths. For a confirmed addition,
   keep the updated image and label it "New item (no baseline)". For a confirmed removal, keep the baseline
   image and label it "Item removed".
   - Compare the images with the target repository's authoritative design references, such as documents named
     in `AGENTS.md` or `CONTRIBUTING.md`. Describe actual visible changes and issues for each item. Check
     palettes, authentic brand assets and component structure. Flag fabricated brand assets, incorrect brand
     colors, deviations from site-wide headers or footers, and extensive crude outlines.
   - Prefer test or sanitized data. Flag images that need redaction in the findings if they contain plaintext
     secrets, tokens, real production accounts or private user data.
4. Before reporting, verify that each delivered `.png`, including comparisons, exists and is nonempty, and that each
   individual web viewport capture (excluding stitched comparisons) matches its expected `width×DPR` by `height×DPR`
   pixels (reporting any mismatch under `Spec or emulation violations`). Confirm that all servers, browsers,
   self-opened preview tabs (`t3_preview_close`) and self-opened device sessions (`device_close`) have exited or
   closed.

## Report Format

```text
Target SHA: <sha>
Baseline stage:
- <page or sample> <viewport, host-container or render spec>: <absolute baseline PNG path>
Updated stage:
- <page or sample> <viewport, host-container or render spec>: comparison <absolute path>
  Before (<baseline SHA>): <absolute path> | After: <absolute path>
- <page or sample> <viewport, host-container or render spec>: New item (no baseline), after: <absolute path>
- <page or sample> <viewport, host-container or render spec>: Item removed, before (<baseline SHA>): <absolute path>
Actual changes and issues (updated stage):
- <page or sample>: <description; for Co-dispatch (`Tickets:`), group visible changes per Ticket (#a, #b)>
Spec or emulation violations (if any):
- <page or sample>: <undeclared non-device spec or failed DPR/UA/device emulation>
```
