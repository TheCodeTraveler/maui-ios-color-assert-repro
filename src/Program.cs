using System.Diagnostics;
using System.Globalization;
using Foundation;
using Microsoft.Maui.DeviceTests;
using UIKit;

namespace ColorAssertRepro;

public static class Program
{
	const int ImageWidth = 200;
	const int ImageHeight = 100;

	// UIColor and CoreGraphics need no UIApplication, and Main runs on the main thread.
	static void Main()
	{
		var mode = Environment.GetEnvironmentVariable("REPRO_MODE") ?? "shipped";
		var seconds = int.Parse(Environment.GetEnvironmentVariable("REPRO_SECONDS") ?? "40", CultureInfo.InvariantCulture);
		var runtime = Type.GetType("Mono.RuntimeStructs") is null && Type.GetType("Mono.Runtime") is null ? "coreclr" : "mono";

		Func<UIImage, UIColor, Task<UIImage>> assertDoesNotContainColor = mode switch
		{
			"fixed" => AssertionExtensions.AssertDoesNotContainColorFixed,
			"keepalive" => AssertionExtensions.AssertDoesNotContainColorKeepingColorsAlive,
			_ => AssertionExtensions.AssertDoesNotContainColor,
		};

		Console.WriteLine($"REPRO-START mode={mode} runtime={runtime} seconds={seconds} framework={System.Runtime.InteropServices.RuntimeInformation.FrameworkDescription}");

		// Widens the race window: the helper's churn already triggers GCs, this makes them land more often.
		new Thread(() =>
		{
			while (true)
			{
				GC.Collect(0, GCCollectionMode.Forced, true);
				Thread.Sleep(1);
			}
		}) { IsBackground = true }.Start();

		var image = AssertionExtensions.CreateSolidImage(UIColor.White, ImageWidth, ImageHeight);
		var iterations = 0;
		var total = Stopwatch.StartNew();
		while (total.Elapsed.TotalSeconds < seconds)
		{
			var call = Stopwatch.StartNew();
			var task = assertDoesNotContainColor(image, UIColor.Red);

			// MAUI awaits this from the main thread, which is idle meanwhile, so the finalizer's release
			// message runs on the main thread at once. Pumping the run loop reproduces that.
			while (!task.IsCompleted)
				NSRunLoop.Main.RunUntil(NSDate.FromTimeIntervalSinceNow(0.005));
			task.GetAwaiter().GetResult();

			iterations++;
			Console.WriteLine($"REPRO-CALL n={iterations} ms={call.ElapsedMilliseconds}");
		}

		Console.WriteLine($"REPRO-DONE iterations={iterations} avgMs={total.ElapsedMilliseconds / Math.Max(iterations, 1)}");
		Console.Out.Flush();
		Environment.Exit(0);
	}
}
