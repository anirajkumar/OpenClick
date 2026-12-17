using System.Net.Http.Headers;
using System.Text;

namespace OpenClick.Core;

public record ModelSettings(ProviderKind Provider, string Model, string ApiKey, string CustomUrl = "");

/// Sends one Claude-shaped request to the chosen provider and returns a Claude-shaped reply.
public class ModelClient(ModelSettings settings, HttpMessageHandler? handler = null, Func<TimeSpan, CancellationToken, Task>? delay = null)
{
    // No redirects: a redirect must never carry the key to another host.
    private readonly HttpClient http = new(handler ?? new SocketsHttpHandler { AllowAutoRedirect = false }) { Timeout = TimeSpan.FromSeconds(180) };

    /// (model, reply) after each successful request, for counting tokens.
    public Action<string, string>? Used { get; init; }

    public async Task<string> Send(string body, Action<string> onRetry, CancellationToken cancel)
    {
        var claude = settings.Provider == ProviderKind.Claude;
        var payload = claude ? body : ChatCompletions.Request(body, settings.Provider, settings.Model);
        var endpoint = settings.Provider.Endpoint(settings.CustomUrl);
        for (var attempt = 0; ; attempt++)
        {
            var last = attempt >= RetryPolicy.MaxAttempts - 1;
            var request = new HttpRequestMessage(HttpMethod.Post, endpoint)
            { Content = new StringContent(payload, Encoding.UTF8, "application/json") };
            if (claude)
            {
                request.Headers.Add("x-api-key", settings.ApiKey);
                request.Headers.Add("anthropic-version", Config.AnthropicVersion);
            }
            else if (settings.Provider != ProviderKind.Ollama && settings.ApiKey.Length > 0)
                request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", settings.ApiKey);

            HttpResponseMessage response;
            try { response = await http.SendAsync(request, cancel); }
            catch (HttpRequestException) when (!last)
            {
                var pause = RetryPolicy.Delay(attempt, null);
                onRetry($"Connection problem, retrying in {Math.Ceiling(pause.TotalSeconds)}s…");
                await (delay ?? Task.Delay)(pause, cancel);
                continue;
            }
            catch (HttpRequestException e) { throw new ApiException("Could not reach the AI service. " + e.Message); }
            catch (TaskCanceledException) when (!cancel.IsCancellationRequested) { throw new ApiException("The AI service took too long."); }

            var status = (int)response.StatusCode;
            if (RetryPolicy.IsRetryable(status) && !last)
            {
                var pause = RetryPolicy.Delay(attempt, response.Headers.RetryAfter?.Delta?.TotalSeconds);
                onRetry($"Busy ({status}), retrying in {Math.Ceiling(pause.TotalSeconds)}s…");
                await (delay ?? Task.Delay)(pause, cancel);
                continue;
            }
            var data = await response.Content.ReadAsStringAsync(cancel);
            try
            {
                var reply = claude ? data : ChatCompletions.Response(data);
                if (!response.IsSuccessStatusCode) Protocol.ParseResponse(reply);   // throws the service's own message
                if (response.IsSuccessStatusCode)
                {
                    var asked = claude ? System.Text.Json.Nodes.JsonNode.Parse(body)?["model"]?.ToString() ?? settings.Model
                        : $"{settings.Provider}/{settings.Model}";
                    Used?.Invoke(asked, reply);
                    return reply;
                }
            }
            catch (ApiException) when (!response.IsSuccessStatusCode && !data.TrimStart().StartsWith('{') && !data.TrimStart().StartsWith('[')) { }
            throw new ApiException($"The AI service answered with error {status}.");
        }
    }
}
