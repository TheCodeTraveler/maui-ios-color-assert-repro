// Copied from dotnet/maui src/TestUtils/src/DeviceTests/ColorComparison.iOS.cs (identical on main 90d22f82
// and tag 11.0.10, 5e4acac2), MIT License, Copyright (c) .NET Foundation and Contributors.
// Changes: ARGBEquivalent is MAUI's body unchanged. ARGBEquivalentKeepingColorsAlive below is the
// keepalive leg's copy with GC.KeepAlive after the two GetRGBA calls; it is not in MAUI.
using UIKit;

namespace Microsoft.Maui.DeviceTests;

public class ColorComparison
{
	const double MinTolerance = 0.000001;

	public static bool ARGBEquivalent(UIColor? color1, UIColor? color2, double? tolerance = null)
	{
		if (tolerance is null)
			tolerance = MinTolerance;

		if (color1 == null && color2 == null)
			return true;
		if (color1 == null || color2 == null)
			return false;

		color1.GetRGBA(out nfloat red1, out nfloat green1, out nfloat blue1, out nfloat alpha1);
		color2.GetRGBA(out nfloat red2, out nfloat green2, out nfloat blue2, out nfloat alpha2);

		return Equal(red1, red2, tolerance.Value)
			&& Equal(green1, green2, tolerance.Value)
			&& Equal(blue1, blue2, tolerance.Value)
			&& Equal(alpha1, alpha2, tolerance.Value);
	}

	public static bool ARGBEquivalentKeepingColorsAlive(UIColor? color1, UIColor? color2, double? tolerance = null)
	{
		if (tolerance is null)
			tolerance = MinTolerance;

		if (color1 == null && color2 == null)
			return true;
		if (color1 == null || color2 == null)
			return false;

		color1.GetRGBA(out nfloat red1, out nfloat green1, out nfloat blue1, out nfloat alpha1);
		color2.GetRGBA(out nfloat red2, out nfloat green2, out nfloat blue2, out nfloat alpha2);

		GC.KeepAlive(color1);
		GC.KeepAlive(color2);

		return Equal(red1, red2, tolerance.Value)
			&& Equal(green1, green2, tolerance.Value)
			&& Equal(blue1, blue2, tolerance.Value)
			&& Equal(alpha1, alpha2, tolerance.Value);
	}

	static bool Equal(nfloat v1, nfloat v2, double tolerance)
	{
		return Math.Abs(v1 - v2) <= tolerance;
	}
}
