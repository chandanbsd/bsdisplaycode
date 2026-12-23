using System.Net;

// Fetches over HTTPS only.
internal static class Downloads
{
    // A response is held in memory, so one larger than this fails like a broken connection.
    private const long MaxBytes = 256L << 20;

    private static readonly HttpClient Client = Create();

    internal static byte[]? Get(string url, TimeSpan timeout, string? checksum = null) =>
        GetAsync(url, timeout, checksum).GetAwaiter().GetResult();

    // Returns null when the server has no such file. Other failures throw.
    internal static async Task<byte[]?> GetAsync(string url, TimeSpan timeout, string? checksum = null)
    {
        if (!url.StartsWith("https://", StringComparison.OrdinalIgnoreCase)) return null;
        using var cancellation = new CancellationTokenSource(timeout);
        using var request = new HttpRequestMessage(HttpMethod.Get, url);
        if (checksum != null) request.Headers.TryAddWithoutValidation("SymbolChecksum", checksum);
        using var response = await Client.SendAsync(request, cancellation.Token).ConfigureAwait(false);
        if (response.StatusCode == HttpStatusCode.NotFound) return null;
        response.EnsureSuccessStatusCode();
        return await response.Content.ReadAsByteArrayAsync(cancellation.Token).ConfigureAwait(false);
    }

    private static HttpClient Create()
    {
        var client = new HttpClient(new SocketsHttpHandler
        {
            AutomaticDecompression = DecompressionMethods.All,
            ConnectTimeout = TimeSpan.FromSeconds(15)
        })
        { Timeout = Timeout.InfiniteTimeSpan, MaxResponseContentBufferSize = MaxBytes };
        client.DefaultRequestHeaders.UserAgent.ParseAdd("BSDisplayCode");
        return client;
    }

    internal static bool IsNetworkFailure(Exception error) =>
        error is HttpRequestException or OperationCanceledException;

    // Writes to a temporary sibling first, so a reader never sees half a file.
    internal static void Save(string path, byte[] data)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var temporary = $"{path}.{Guid.NewGuid():N}.part";
        File.WriteAllBytes(temporary, data);
        File.Move(temporary, path, overwrite: true);
    }
}
