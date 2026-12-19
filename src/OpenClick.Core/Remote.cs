// The little HTTP the phone remote speaks, and its safety checks. Mirrors the Mac's RemoteRequest.
using System;
using System.Collections.Generic;
using System.Linq;
using System.Net;
using System.Security.Cryptography;
using System.Text;

namespace OpenClick.Core;

public enum RemoteParse { Incomplete, Invalid, Ready }

public record RemoteRequest(string Method, string Path, string Token, byte[] Body)
{
    public const int MaxBytes = 8192, MaxAudioBytes = 700_000;

    public static RemoteParse Parse(byte[] data, out RemoteRequest? request)
    {
        request = null;
        var voice = data.AsSpan().StartsWith("POST /voice "u8);
        var limit = voice ? MaxAudioBytes : MaxBytes;
        if (data.Length > limit + (voice ? MaxBytes : 0)) return RemoteParse.Invalid;
        if (data.Length > 0 && data[0] is < (byte)'A' or > (byte)'Z') return RemoteParse.Invalid;
        var end = data.AsSpan().IndexOf("\r\n\r\n"u8);
        if (end < 0) return RemoteParse.Incomplete;
        var lines = Encoding.UTF8.GetString(data, 0, end).Split("\r\n");
        var first = lines[0].Split(' ', StringSplitOptions.RemoveEmptyEntries);
        if (first.Length != 3) return RemoteParse.Invalid;
        var token = "";
        var length = 0;
        foreach (var line in lines.Skip(1))
        {
            var parts = line.Split(':', 2, StringSplitOptions.TrimEntries);
            if (parts.Length != 2) continue;
            if (parts[0].Equals("x-token", StringComparison.OrdinalIgnoreCase)) token = parts[1];
            if (parts[0].Equals("content-length", StringComparison.OrdinalIgnoreCase)) length = int.TryParse(parts[1], out var n) ? n : -1;
        }
        if (length < 0 || length > limit) return RemoteParse.Invalid;
        if (data.Length - end - 4 < length) return RemoteParse.Incomplete;
        request = new(first[0], first[1], token, data.AsSpan(end + 4, length).ToArray());
        return RemoteParse.Ready;
    }

    /// Compares in constant time so the token can't be guessed a character at a time.
    public static bool Matches(string given, string secret) =>
        secret.Length > 0 && CryptographicOperations.FixedTimeEquals(Encoding.UTF8.GetBytes(given), Encoding.UTF8.GetBytes(secret));

    /// Only devices on your own network may connect.
    public static bool IsLocal(IPAddress address)
    {
        if (address.IsIPv4MappedToIPv6) address = address.MapToIPv4();
        if (IPAddress.IsLoopback(address)) return true;
        var b = address.GetAddressBytes();
        if (b.Length != 4) return address.IsIPv6LinkLocal || address.IsIPv6UniqueLocal;
        return b[0] == 10 || (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254) || (b[0] == 172 && b[1] is >= 16 and <= 31);
    }
}

/// One device guessing the link is locked out for a minute, and none may hold many connections.
public class RemoteDoor
{
    public const int MaxOpen = 12, MaxWrong = 10;
    private readonly Dictionary<string, int> wrong = [], open = [];
    private readonly Dictionary<string, DateTime> locked = [];

    public bool IsLocked(string host, DateTime now) => locked.TryGetValue(host, out var until) && now < until;

    public void Refused(string host, DateTime now)
    {
        if (wrong.Count > 500) wrong.Clear();
        foreach (var old in locked.Where(l => l.Value <= now).Select(l => l.Key).ToList()) locked.Remove(old);
        wrong[host] = wrong.GetValueOrDefault(host) + 1;
        if (wrong[host] < MaxWrong) return;
        wrong.Remove(host);
        locked[host] = now.AddSeconds(60);
    }

    public void Welcomed(string host) => wrong.Remove(host);

    public bool Enter(string host)
    {
        if (open.GetValueOrDefault(host) >= MaxOpen) return false;
        open[host] = open.GetValueOrDefault(host) + 1;
        return true;
    }

    public void Leave(string host)
    {
        if (open.GetValueOrDefault(host) > 1) open[host]--;
        else open.Remove(host);
    }
}

/// The phone as a trackpad.
public record PointerCommand(char Kind, int X = 0, int Y = 0)
{
    public static PointerCommand? Parse(string body)
    {
        var parts = body.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length == 0 || parts[0].Length != 1) return null;
        var numbers = new int[parts.Length - 1];
        for (var i = 1; i < parts.Length; i++)
            if (!int.TryParse(parts[i], out numbers[i - 1])) return null;
        return (parts[0][0], numbers.Length) switch
        {
            ('m', 2) => new('m', Math.Clamp(numbers[0], -500, 500), Math.Clamp(numbers[1], -500, 500)),
            ('s', 1) => new('s', 0, Math.Clamp(numbers[0], -20, 20)),
            ('c' or 'd' or 'r', 0) => new(parts[0][0]),
            _ => null,
        };
    }
}
