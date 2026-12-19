// A phone on your own Wi-Fi can send commands. Off unless switched on; every request needs the link's secret.
using System;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Security;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using OpenClick.Core;

namespace OpenClick;

internal sealed class PhoneRemote : IDisposable
{
    private static readonly int[] Ports = [8766, 8767, 47615, 47616];
    private TcpListener? listener;
    private X509Certificate2? certificate;
    private readonly RemoteDoor door = new();

    public string Token { get; set; } = "";
    public string? Link { get; private set; }
    /// Answers an authorised request: status, content type and body.
    public Func<RemoteRequest, Task<(string Status, string Type, byte[] Body)>>? Handle { get; set; }

    public string? Start(bool secure)
    {
        Stop();
        var address = LocalAddress();
        if (address == null) return "Connect this PC to Wi-Fi first.";
        try { if (secure) certificate = Certificate(address); }
        catch (Exception e) when (e is CryptographicException or IOException or UnauthorizedAccessException) { return "Couldn't create the HTTPS certificate."; }
        foreach (var port in Ports)
        {
            var next = new TcpListener(IPAddress.Any, port);
            try { next.Start(); }
            catch (SocketException) { continue; }
            listener = next;
            // The token sits after "#", which browsers never send in the request line.
            Link = $"{(secure ? "https" : "http")}://{address}:{port}/#{Token}";
            _ = Accept(next);
            return null;
        }
        return "Couldn't start the remote: no free port.";
    }

    private async Task Accept(TcpListener from)
    {
        while (from == listener)
        {
            TcpClient client;
            try { client = await from.AcceptTcpClientAsync(); }
            catch (Exception e) when (e is SocketException or ObjectDisposedException or InvalidOperationException) { return; }
            _ = Serve(client, certificate);
        }
    }

    private async Task Serve(TcpClient client, X509Certificate2? secure)
    {
        using var held = client;
        if (client.Client.RemoteEndPoint is not IPEndPoint from || !RemoteRequest.IsLocal(from.Address)) return;
        var host = from.Address.ToString();
        lock (door) if (!door.Enter(host)) return;
        // Don't let a silent connection linger.
        using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(20));
        try
        {
            Stream stream = client.GetStream();
            if (secure != null)
            {
                var tls = new SslStream(stream);
                await tls.AuthenticateAsServerAsync(new SslServerAuthenticationOptions { ServerCertificate = secure }, limit.Token);
                stream = tls;
            }
            var data = new MemoryStream();
            var chunk = new byte[4096];
            RemoteRequest? request = null;
            while (request == null)
            {
                var read = await stream.ReadAsync(chunk, limit.Token);
                if (read == 0) return;
                data.Write(chunk, 0, read);
                if (RemoteRequest.Parse(data.ToArray(), out request) == RemoteParse.Invalid) return;
            }
            var (status, type, body) = await Answer(request, host);
            var head = $"HTTP/1.1 {status}\r\nContent-Type: {type}\r\nContent-Length: {body.Length}\r\n"
                + "Cache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nX-Frame-Options: DENY\r\nConnection: close\r\n\r\n";
            await stream.WriteAsync(Encoding.UTF8.GetBytes(head), limit.Token);
            await stream.WriteAsync(body, limit.Token);
            await stream.FlushAsync(limit.Token);
        }
        catch (Exception e) when (e is IOException or SocketException or OperationCanceledException or ObjectDisposedException
                                  or System.Security.Authentication.AuthenticationException) { }
        finally { lock (door) door.Leave(host); }
    }

    private async Task<(string, string, byte[])> Answer(RemoteRequest request, string host)
    {
        static (string, string, byte[]) Text(string status, string text) => (status, "text/plain; charset=utf-8", Encoding.UTF8.GetBytes(text));
        if (request is { Method: "GET", Path: "/" })
        {
            using var page = typeof(PhoneRemote).Assembly.GetManifestResourceStream("remote.html")!;
            var copy = new MemoryStream();
            page.CopyTo(copy);
            return ("200 OK", "text/html; charset=utf-8", copy.ToArray());
        }
        if (request.Method == "GET" && (request.Path.StartsWith("/apple-touch-icon") || request.Path is "/icon.png" or "/nono.wav" or "/favicon.ico"))
            return Text("404 Not Found", "");
        lock (door)
        {
            if (door.IsLocked(host, DateTime.UtcNow) || !RemoteRequest.Matches(request.Token, Token))
            {
                door.Refused(host, DateTime.UtcNow);
                return Text("403 Forbidden", "Wrong or old link.");
            }
            door.Welcomed(host);
        }
        return Handle == null ? Text("404 Not Found", "") : await Handle(request);
    }

    /// A certificate made on this PC, kept protected for this Windows user.
    private static X509Certificate2 Certificate(IPAddress address)
    {
        var file = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "OpenClick", $"remote-{address}.pfx");
        if (File.Exists(file))
        {
            var saved = X509CertificateLoader.LoadPkcs12(ProtectedData.Unprotect(File.ReadAllBytes(file), null, DataProtectionScope.CurrentUser), null);
            if (saved.NotAfter > DateTime.Now.AddDays(1)) return saved;
        }
        using var key = RSA.Create(2048);
        var request = new CertificateRequest("CN=OpenClick Remote", key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        var names = new SubjectAlternativeNameBuilder();
        names.AddIpAddress(address);
        request.CertificateExtensions.Add(names.Build());
        request.CertificateExtensions.Add(new X509BasicConstraintsExtension(false, false, 0, true));
        request.CertificateExtensions.Add(new X509EnhancedKeyUsageExtension([new Oid("1.3.6.1.5.5.7.3.1")], false));
        using var made = request.CreateSelfSigned(DateTimeOffset.Now.AddDays(-1), DateTimeOffset.Now.AddDays(397));
        var pfx = made.Export(X509ContentType.Pfx);
        Directory.CreateDirectory(Path.GetDirectoryName(file)!);
        File.WriteAllBytes(file, ProtectedData.Protect(pfx, null, DataProtectionScope.CurrentUser));
        // Windows' TLS cannot use a key held only in memory, so load the exported copy.
        return X509CertificateLoader.LoadPkcs12(pfx, null);
    }

    /// The Wi-Fi or Ethernet address of the connection that has a gateway.
    private static IPAddress? LocalAddress() => NetworkInterface.GetAllNetworkInterfaces()
        .Where(n => n.OperationalStatus == OperationalStatus.Up && n.NetworkInterfaceType != NetworkInterfaceType.Loopback)
        .Select(n => n.GetIPProperties())
        .Where(p => p.GatewayAddresses.Count > 0)
        .SelectMany(p => p.UnicastAddresses)
        .Select(a => a.Address)
        .FirstOrDefault(a => a.AddressFamily == AddressFamily.InterNetwork && RemoteRequest.IsLocal(a));

    public void Stop()
    {
        var old = listener;
        listener = null;
        Link = null;
        certificate = null;
        old?.Stop();
    }

    public void Dispose() => Stop();
}
