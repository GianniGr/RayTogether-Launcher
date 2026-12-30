using System;
using System.Diagnostics;
using System.IO;
using System.Net.Http;
using System.Threading.Tasks;
using System.Windows.Media.Imaging;

namespace RayTogether
{
    // Managed mode can fetch these four images. Updates.Download stays disabled.
    internal static class Artwork
    {
        static readonly string[,] Names = {
            { "873425bd287543f18a0ce863075804d45d730f8178a2093a9aee785b8b063e0b.jpg",
              "ca00658a5b1e8e547779555cea80c79057ff144dfefff329e1dd3595502e7928.png" },
            { "18256c04b75ed0574896ec22da6b79b22ca133deb03e359dd783ddccdeec65d9.jpg",
              "70f8a7afd5d8507c040c16aacea2a25d2e73a1cde73d73ec93605a955f456775.png" }
        };
        const int Limit = 8 << 20;
        static readonly HttpClient Images = new HttpClient(new HttpClientHandler
        {
            AllowAutoRedirect = false,
            UseCookies = false
        })
        {
            BaseAddress = new Uri("https://images.gog-statics.com/"),
            MaxResponseContentBufferSize = Limit,
            Timeout = TimeSpan.FromSeconds(10)
        };

        static Artwork() => Images.DefaultRequestHeaders.UserAgent.ParseAdd("RayTogether/" + Updates.Current);

        static BitmapSource Decode(Stream stream, bool icon)
        {
            if (stream.Length == 0 || stream.Length > Limit) throw new InvalidDataException("Invalid image size.");
            // Check the dimensions before allocating the full bitmap. The GOG
            // originals are 128 x 128 and 2560 x 670 respectively.
            BitmapDecoder decoder = icon
                ? (BitmapDecoder)new PngBitmapDecoder(stream, BitmapCreateOptions.None, BitmapCacheOption.OnDemand)
                : new JpegBitmapDecoder(stream, BitmapCreateOptions.None, BitmapCacheOption.OnDemand);
            var frame = decoder.Frames[0];
            if (frame.PixelWidth > (icon ? 512 : 4096) || frame.PixelHeight > (icon ? 512 : 2048))
                throw new InvalidDataException("Artwork dimensions are too large.");
            var image = new CachedBitmap(frame, BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
            image.Freeze();
            return image;
        }

        internal static async Task<BitmapSource> Load(string root, int index, bool icon)
        {
            string name = Names[index, icon ? 1 : 0];
            // Retain the standalone cache. A portable install owns its own copy.
            string folder = RecompLauncher.Managed ? Path.Combine(root, "cache", "artwork") : root;
            string path = Path.Combine(folder, name);
            if (File.Exists(path))
            {
                try
                {
                    using (var file = File.OpenRead(path)) return Decode(file, icon);
                }
                catch (Exception ex) { Debug.WriteLine(ex.Message); } // Retry an unreadable cache entry.
            }

            var bytes = await Images.GetByteArrayAsync(name).ConfigureAwait(false);
            BitmapSource image;
            using (var stream = new MemoryStream(bytes, false)) image = Decode(stream, icon);
            string tmp = Path.Combine(folder, Guid.NewGuid().ToString("N") + ".part");
            try
            {
                Directory.CreateDirectory(folder);
                using (var file = new FileStream(tmp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                    file.Write(bytes, 0, bytes.Length);
                if (File.Exists(path)) File.Replace(tmp, path, null);
                else File.Move(tmp, path);
            }
            catch (Exception ex) when (ex is IOException || ex is UnauthorizedAccessException)
            {
                // Still display the picture if writing the cache failed.
                Debug.WriteLine(ex.Message);
                try { File.Delete(tmp); }
                catch (IOException) { }
                catch (UnauthorizedAccessException) { }
            }
            return image;
        }
    }
}
