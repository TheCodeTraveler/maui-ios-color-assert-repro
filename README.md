# maui-ios-color-assert-repro

dotnet/maui's iOS device-test helper `AssertDoesNotContainColor` creates a `UIColor` for every pixel on a thread-pool thread. On .NET 11 CoreCLR that intermittently crashes with `SIGSEGV` in `CGColor.Retain`. Mono hid it. This is MAUI test infrastructure (`src/TestUtils/src/DeviceTests`), not shipped product code.

Upstream issue: (to be filed)
CI: (run link added after the first run)

## Repro

Needs macOS, Xcode 27.2 and the .NET 11.0.100 SDK with `dotnet workload install ios --version 11.0.100.1`.

```sh
dotnet build ColorAssertRepro.csproj -c Release
xcrun simctl boot <simulator>   # any booted iOS 27 simulator
xcrun simctl install booted bin/Release/net11.0-ios/iossimulator-arm64/ColorAssertRepro.app
SIMCTL_CHILD_REPRO_MODE=shipped xcrun simctl launch --console-pty booted com.example.colorassertrepro
```

The race is probabilistic: rerun until it crashes (CI retries up to 8 times).

| | Observed (bug leg) | Expected |
| --- | --- | --- |
| Result | `Fatal error. Got a SIGSEGV`, stack `CGColor.Retain` <- `CGColor..ctor` <- `GetINativeObject` <- `UIColor.get_CGColor` <- `GetRGBA` <- `ColorComparison.ARGBEquivalent` <- `AssertDoesNotContainColor` (thread pool) | the scan finishes and prints `REPRO-DONE` |

## Versions

.NET SDK 11.0.100, workload set 11.0.100.1 (Microsoft.iOS 27.2.11039), Xcode 27.2, iOS simulator arm64. The helper is copied verbatim (MIT, notices kept) from dotnet/maui `main` 90d22f82, identical on tag `11.0.10` (5e4acac2): `src/TestUtils/src/DeviceTests/AssertionExtensions.iOS.cs` and `ColorComparison.iOS.cs`. The app needs no MAUI package.

## Legs

The app renders a 200x100 white image (MAUI's `LargeImagesResizeCorrectly` size), then repeatedly calls the helper on the main thread for 40 seconds while a background thread forces gen-0 GCs. The main thread pumps its run loop, as it is idle when MAUI awaits the helper. `REPRO-START` and `REPRO-DONE` markers must be present, so a leg that did not run fails.

| Leg | Runtime | Helper | Passes when |
| --- | --- | --- | --- |
| `bug` | CoreCLR | as shipped | at least one attempt crashes with `SIGSEGV` and `CGColor` in the stack |
| `control-mono` | Mono (`UseMonoRuntime=true`) | as shipped | 3 of 3 attempts print `REPRO-DONE` |
| `keepalive` | CoreCLR | `GC.KeepAlive(color1/color2)` after `GetRGBA` | 3 of 3 clean; shows the missing KeepAlive is the cause |
| `fix` | CoreCLR | render once, `GetRGBA` once, byte scan | 3 of 3 clean |

The workflow is green only when `bug` shows the crash and the other three are clean. Each leg's job summary lists expected vs observed per attempt; logs and any `.ips` crash reports are uploaded as artifacts. Each `REPRO-CALL` line also prints the call time: the shipped helper re-renders the whole image per pixel (about 20,000 renders per call), the fix does not.

## Root cause and fix

The helper does `new UIColor(...)` per pixel (`ColorAtPoint`, which also re-renders the full `CGImage` per pixel) inside `Task.Run`, then reads `UIColor.CGColor` through `GetRGBA`. The generated direct-binding getter has no `GC.KeepAlive(this)` after `objc_msgSend` (the underlying gap is dotnet/macios#10146). With CoreCLR's precise GC the temporary `UIColor` can be collected mid-call, its release runs on the idle main thread, and the borrowed `CGColorRef` is freed before the worker retains it. The heavy per-pixel garbage makes GCs land in that window often.

Fix (test-only, one file): in `AssertDoesNotContainColor`, call `GetPixelData` and `unexpectedColor.GetRGBA` once on the calling thread and scan the bytes, as `AssertContainsColor` already does after dotnet/maui#36121 (commit 3d806bedcd fixed both, c2f039f588 kept only that half). Optionally add `GC.KeepAlive` after `GetRGBA` in `ColorComparison`. `AssertEqualAsync` has the same per-pixel pattern.

## License

MIT. The copied MAUI helper files keep their upstream notice (.NET Foundation and Contributors, MIT).
