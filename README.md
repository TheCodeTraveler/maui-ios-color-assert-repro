# maui-ios-color-assert-repro

dotnet/maui's iOS device-test helper `AssertDoesNotContainColor` creates a `UIColor` for every pixel on a thread-pool thread. On .NET 11 CoreCLR that intermittently crashes with `SIGSEGV` in `CGColor.Retain`. The Mono control did not crash, plausibly because Mono's conservative stack scanning keeps the temporary alive. This is MAUI test infrastructure (`src/TestUtils/src/DeviceTests`), not shipped product code.

Upstream issue: [dotnet/maui#41313](https://github.com/dotnet/maui/issues/41313)
CI: [run 47411786732](https://github.com/TheCodeTraveler/maui-ios-color-assert-repro/actions/runs/47411786732) (commit a5bdf19b)

## Repro

Needs macOS, Xcode 27.2 and the .NET 11.0.100 SDK with `dotnet workload install ios --version 11.0.100.1`.

```sh
dotnet build ColorAssertRepro.csproj -c Release
xcrun simctl boot <udid of an iOS 27 simulator>
xcrun simctl install booted bin/Release/net11.0-ios/iossimulator-arm64/ColorAssertRepro.app
SIMCTL_CHILD_REPRO_MODE=shipped xcrun simctl launch --console-pty booted com.example.colorassertrepro
```

The mirror of CI (all attempts of one job, with the verdict):

```sh
UDID=<udid> APP=bin/Release/net11.0-ios/iossimulator-arm64/ColorAssertRepro.app scripts/run-leg.sh bug bug coreclr shipped 8 40
```

The race is probabilistic. Every CI job runs 8 attempts of 40 seconds.

| | Observed (`bug` job, this repo's CI) | Expected |
| --- | --- | --- |
| Result | `Fatal error. Got a SIGSEGV`, stack `CGColor.Retain` <- `CGColor..ctor` <- `GetINativeObject` <- `UIColor.get_CGColor` <- `GetRGBA` <- `ColorComparison.ARGBEquivalent` <- `AssertDoesNotContainColor` (thread pool). In [run 47411786732](https://github.com/TheCodeTraveler/maui-ios-color-assert-repro/actions/runs/47411786732) the `bug` job crashed in 8 of 8 attempts, in the first call, 0.3 to 1.6 s after `REPRO-START` (7 with `CGColor.Retain` on top, 1 with `objc_msgSend`). Across runs 47407186362 and 47411786732, 16 of 16 attempts crashed | the scan finishes and prints `REPRO-DONE` |

Stack from this repo's CI (run 47411786732, `bug` job, attempt 1, `results/bug/console-1.txt`, verbatim):

```
Fatal error.
Got a SIGSEGV while executing native code. This usually indicates
a fatal error in the runtime or one of the native libraries
used by your application.
   at CoreGraphics.CGColor.Retain()
   at CoreGraphics.CGColor..ctor(ObjCRuntime.NativeHandle, Boolean)
   at DynamicClass.InvokeStub_CGColor..ctor(System.Object, System.Span`1<System.Object>)
   at System.Reflection.MethodBaseInvoker.InvokeWithFewArgs(System.Object, System.Reflection.BindingFlags, System.Reflection.Binder, System.Object[], System.Globalization.CultureInfo)
   at System.Reflection.RuntimeConstructorInfo.Invoke(System.Reflection.BindingFlags, System.Reflection.Binder, System.Object[], System.Globalization.CultureInfo)
   at ObjCRuntime.Runtime.ConstructINativeObject[[System.__Canon, System.Private.CoreLib, Version=11.0.0.0, Culture=neutral, PublicKeyToken=7cec85d7bea7798e]](IntPtr, Boolean, System.Type, System.Type, MissingCtorResolution, IntPtr, System.RuntimeMethodHandle)
   at ObjCRuntime.Runtime.GetINativeObject[[System.__Canon, System.Private.CoreLib, Version=11.0.0.0, Culture=neutral, PublicKeyToken=7cec85d7bea7798e]](IntPtr, Boolean, System.Type, Boolean, IntPtr, System.RuntimeMethodHandle)
   at UIKit.UIColor.get_CGColor()
   at UIKit.UIColor.GetRGBA(System.Runtime.InteropServices.NFloat ByRef, System.Runtime.InteropServices.NFloat ByRef, System.Runtime.InteropServices.NFloat ByRef, System.Runtime.InteropServices.NFloat ByRef)
   at Microsoft.Maui.DeviceTests.ColorComparison.ARGBEquivalent(UIKit.UIColor, UIKit.UIColor, System.Nullable`1<Double>)
   at Microsoft.Maui.DeviceTests.AssertionExtensions+<>c__DisplayClass5_0.<AssertDoesNotContainColor>b__0()
   at System.Threading.Tasks.Task`1[[System.__Canon, System.Private.CoreLib, Version=11.0.0.0, Culture=neutral, PublicKeyToken=7cec85d7bea7798e]].InnerInvoke()
   at System.Threading.ExecutionContext.RunFromThreadPoolDispatchLoop(System.Threading.Thread, System.Threading.ExecutionContext, System.Threading.ContextCallback, System.Object)
   at System.Threading.Tasks.Task.ExecuteWithThreadLocal(System.Threading.Tasks.Task ByRef, System.Threading.Thread)
   at System.Threading.ThreadPoolWorkQueue.DispatchItemWithAutoreleasePool(System.Object, System.Threading.Thread)
   at System.Threading.ThreadPoolWorkQueue.Dispatch()
   at System.Threading.PortableThreadPool+WorkerThread.WorkerDoWork(System.Threading.PortableThreadPool)
   at System.Threading.PortableThreadPool+WorkerThread.WorkerThreadStart()
   at System.Threading.Thread.StartCallback(System.Threading.Thread*)
```

## Versions

.NET SDK 11.0.100 and .NET 11.0.0 CoreCLR, workload set 11.0.100.1 (Microsoft.iOS 27.2.11039). CI: GitHub image `xcode-27-arm64` 20261123.0387.2, macOS 27.0.1 (26A434), Xcode 27.2 (27B52), iPhone 18 Pro simulator on iOS 27.2 (24B8117). The helper is copied from dotnet/maui `main` 90d22f82, identical on tag `11.0.10` (5e4acac2): `src/TestUtils/src/DeviceTests/AssertionExtensions.iOS.cs` and `ColorComparison.iOS.cs` (MIT, notices kept). The app needs no MAUI package.

Changes to the copy (also listed in the file headers):

- `AssertDoesNotContainColor`: the `withinRectModifier` and `logger` parameters are dropped, `Graphics.RectF` becomes `System.Drawing.RectangleF`, and `XunitException` (via `CreateColorError`) becomes `InvalidOperationException`. The per-pixel loop is unchanged.
- Other MAUI-only members of `AssertionExtensions` are removed; `CreateSolidImage` is added to render the test image.
- `ColorComparison.ARGBEquivalent` is MAUI's body unchanged.
- Added, not in MAUI: `ARGBEquivalentKeepingColorsAlive` and `AssertDoesNotContainColorKeepingColorsAlive` (`keepalive` job), and `AssertDoesNotContainColorFixed` (`fix` job). Each job calls its own copy, so the `bug` job runs the shipped code.

## Jobs

The app renders a 200x100 white image (MAUI's `LargeImagesResizeCorrectly` size), then repeatedly calls the helper on the main thread for 40 seconds while a background thread forces gen-0 GCs. The main thread pumps its run loop, as it is idle when MAUI awaits the helper. `REPRO-START` and `REPRO-DONE` markers must be present, so a job that did not run fails.

All jobs get the same exposure: 8 attempts x 40 seconds, and the `bug` job does not stop at its first crash. In run 47411786732 the clean jobs made 64 (`keepalive`), 63 (`control-mono`) and 39,680 (`fix`) calls.

| Job | Runtime | Helper | Passes when |
| --- | --- | --- | --- |
| `bug` | CoreCLR | as shipped | at least 1 attempt crashes with the signature |
| `control-mono` | Mono (net10.0-ios, Microsoft.iOS 26.0.11017, Mono .NET 10.0.15, same SDK 11.0.100; .NET 11 cannot build Mono for iOS) | as shipped | 0 crashes, 8 of 8 print `REPRO-DONE` |
| `keepalive` | CoreCLR | `GC.KeepAlive(color1/color2)` after `GetRGBA` | 0 crashes, 8 of 8 clean; shows the missing KeepAlive is the cause |
| `fix` | CoreCLR | render once, `GetRGBA` once, byte scan | 0 crashes, 8 of 8 clean |

The crash signature is read from the CoreCLR fatal-error block in the console: `Got a SIGSEGV`, then `at UIKit.UIColor.get_CGColor()` and `AssertDoesNotContainColor` in the stack that follows. The summary also records whether `CoreGraphics.CGColor.Retain()` is the top frame. `.ips` crash reports are artifacts only.

The Mono control differs from the `bug` job in target framework, iOS bindings and BCL, so `keepalive` is the tight control: the same code and runtime plus `GC.KeepAlive`.

Cost per scan of the 200x100 image: about 4 to 9 s with the shipped helper, 7 to 16 ms with the fix.

The workflow is green only when `bug` crashes and the other three jobs are clean. Each job summary lists per attempt the REPRO-CALL count (the exposure), the result and seconds to each crash, plus the first call's time: the shipped helper re-renders the whole image per pixel (about 20,000 renders per call), the fix does not.

## Root cause and fix

The helper does `new UIColor(...)` per pixel (`ColorAtPoint`, which also re-renders the full `CGImage` per pixel) inside `Task.Run`, then reads `UIColor.CGColor` through `GetRGBA`. The generated direct-binding getter has no `GC.KeepAlive(this)` after `objc_msgSend` (the underlying gap is dotnet/macios#10146). With CoreCLR's precise GC the temporary `UIColor` can be collected mid-call, its release runs on the idle main thread, and the borrowed `CGColorRef` is freed before the worker retains it. The heavy per-pixel garbage makes GCs land in that window often.

Fix (test-only, one file): in `AssertDoesNotContainColor`, call `GetPixelData` and `unexpectedColor.GetRGBA` once on the calling thread and scan the bytes, as `AssertContainsColor` already does after dotnet/maui#36121 (commit 3d806bedcd fixed both, c2f039f588 kept only that half). Optionally add `GC.KeepAlive` after `GetRGBA` in `ColorComparison`. `AssertEqualAsync` has the same per-pixel pattern.

## License

MIT. The copied MAUI helper files keep their upstream notice (.NET Foundation and Contributors, MIT).
