// Copied from dotnet/maui src/TestUtils/src/DeviceTests/AssertionExtensions.iOS.cs (identical on main 90d22f82
// and tag 11.0.10, 5e4acac2), MIT License, Copyright (c) .NET Foundation and Contributors.
// Changes: XunitException replaced by InvalidOperationException, MAUI-only members removed,
// and the "Fixed" variants at the bottom added for the fix leg.
using System.Drawing;
using CoreGraphics;
using UIKit;

namespace Microsoft.Maui.DeviceTests;

public static class AssertionExtensions
{
	const int PixelComponentCount = 4;

	public static UIImage CreateSolidImage(UIColor color, int width, int height)
	{
		UIGraphics.BeginImageContextWithOptions(new CGSize(width, height), true, 1);
		var context = UIGraphics.GetCurrentContext()!;
		context.SetFillColor(color.CGColor);
		context.FillRect(new CGRect(0, 0, width, height));
		var image = UIGraphics.GetImageFromCurrentImageContext();
		UIGraphics.EndImageContext();
		return image!;
	}

	public static UIColor ColorAtPoint(this UIImage bitmap, int x, int y)
	{
		var pixel = bitmap.GetPixel(x, y);

		var color = new UIColor(
			pixel[0] / 255.0f,
			pixel[1] / 255.0f,
			pixel[2] / 255.0f,
			pixel[3] / 255.0f);

		return color;
	}

	public static byte[] GetPixel(this UIImage bitmap, int x, int y)
	{
		var dataBytes = GetPixelData(bitmap, out _, out _, out var bytesPerRow);

		var pixelLocation = (bytesPerRow * y) + PixelComponentCount * x;

		var pixel = new byte[]
		{
			dataBytes[pixelLocation],
			dataBytes[pixelLocation + 1],
			dataBytes[pixelLocation + 2],
			dataBytes[pixelLocation + 3],
		};

		return pixel;
	}

	static byte[] GetPixelData(UIImage bitmap, out int width, out int height, out int bytesPerRow)
	{
		var cgImage = bitmap.CGImage!;
		width = (int)cgImage.Width;
		height = (int)cgImage.Height;
		bytesPerRow = PixelComponentCount * width;

		var dataBytes = new byte[width * height * PixelComponentCount];
		using var colorSpace = CGColorSpace.CreateDeviceRGB();
		using var context = new CGBitmapContext(
			dataBytes,
			width,
			height,
			8,
			bytesPerRow,
			colorSpace,
			CGBitmapFlags.ByteOrder32Big | CGBitmapFlags.PremultipliedLast);

		context.DrawImage(new CGRect(0, 0, width, height), cgImage);
		return dataBytes;
	}

	public static Task<UIImage> AssertDoesNotContainColor(this UIImage bitmap, UIColor unexpectedColor)
	{
		return Task.Run(() =>
		{
			var imageRect = new RectangleF(0, 0, (float)bitmap.Size.Width.Value, (float)bitmap.Size.Height.Value);

			for (int x = (int)imageRect.X; x < (int)imageRect.Width; x++)
			{
				for (int y = (int)imageRect.Y; y < (int)imageRect.Height; y++)
				{
					if (ColorComparison.ARGBEquivalent(bitmap.ColorAtPoint(x, y), unexpectedColor))
					{
						throw new InvalidOperationException($"Color {unexpectedColor} was found at point {x}, {y}.");
					}
				}
			}

			return bitmap;
		});
	}

	// The fix: render once, read the color once on the calling thread, scan bytes on the pool.
	// Same shape and tolerance as the helper's AssertContainsColor, which MAUI already fixed this way.
	public static Task<UIImage> AssertDoesNotContainColorFixed(this UIImage bitmap, UIColor unexpectedColor)
	{
		var pixelData = GetPixelData(bitmap, out _, out _, out var bytesPerRow);
		unexpectedColor.GetRGBA(out var red, out var green, out var blue, out var alpha);
		const double colorTolerance = 0.000001;
		var imageRect = new RectangleF(0, 0, (float)bitmap.Size.Width.Value, (float)bitmap.Size.Height.Value);

		return Task.Run(() =>
		{
			for (int x = (int)imageRect.X; x < (int)imageRect.Width; x++)
			{
				for (int y = (int)imageRect.Y; y < (int)imageRect.Height; y++)
				{
					var pixelLocation = (bytesPerRow * y) + PixelComponentCount * x;
					if (Math.Abs(pixelData[pixelLocation] / 255.0 - red) <= colorTolerance
						&& Math.Abs(pixelData[pixelLocation + 1] / 255.0 - green) <= colorTolerance
						&& Math.Abs(pixelData[pixelLocation + 2] / 255.0 - blue) <= colorTolerance
						&& Math.Abs(pixelData[pixelLocation + 3] / 255.0 - alpha) <= colorTolerance)
					{
						throw new InvalidOperationException($"Color {unexpectedColor} was found at point {x}, {y}.");
					}
				}
			}

			return bitmap;
		});
	}
}
