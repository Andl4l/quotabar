using System.Diagnostics;
using System.Drawing.Drawing2D;
using System.Net.Http.Headers;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Microsoft.Win32;

namespace QuotaBar;

internal static class Program
{
    [STAThread]
    private static void Main()
    {
        using var mutex = new Mutex(true, "Global\\QuotaBar_Andl4l_SingleInstance", out bool createdNew);
        if (!createdNew)
        {
            return;
        }

        ApplicationConfiguration.Initialize();
        Application.Run(new TrayAppContext());
    }
}

// MARK: - Models

internal sealed record QuotaMetric(
    string Id,
    string Label,
    int? Percent,
    double? Fraction,
    string PrimaryValue,
    string Subtitle,
    bool IsWarning
);

internal sealed record ProviderSection(
    string Id,
    string Name,
    List<QuotaMetric> Metrics,
    string? Error,
    bool NeedsLogin
);

internal sealed class AppSettings
{
    public int RefreshIntervalSeconds { get; set; } = 300; // 60, 300, 900, 0
    public bool LowQuotaAlerts { get; set; } = true;
    public double OpenAIBudget { get; set; } = 20.0;
    public double AnthropicBudget { get; set; } = 20.0;
}

internal sealed class SecretsBlob
{
    public string OpenRouterKey { get; set; } = "";
    public string OpenAIAdminKey { get; set; } = "";
    public string AnthropicAdminKey { get; set; } = "";
    public string DeepSeekKey { get; set; } = "";
}

// MARK: - Storage (DPAPI for API keys, JSON for non-secret settings)

internal static class LocalStore
{
    private static readonly string AppDir = Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "QuotaBar"
    );
    private static readonly string SettingsPath = Path.Combine(AppDir, "settings.json");
    private static readonly string SecretsPath = Path.Combine(AppDir, "secrets.dat");
    private const string RunKeyPath = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string RunValueName = "QuotaBar";

    public static AppSettings LoadSettings()
    {
        try
        {
            if (File.Exists(SettingsPath))
            {
                var json = File.ReadAllText(SettingsPath, Encoding.UTF8);
                return JsonSerializer.Deserialize<AppSettings>(json) ?? new AppSettings();
            }
        }
        catch
        {
        }
        return new AppSettings();
    }

    public static void SaveSettings(AppSettings settings)
    {
        Directory.CreateDirectory(AppDir);
        var json = JsonSerializer.Serialize(settings, new JsonSerializerOptions { WriteIndented = true });
        File.WriteAllText(SettingsPath, json, Encoding.UTF8);
    }

    public static SecretsBlob LoadSecrets()
    {
        try
        {
            if (File.Exists(SecretsPath))
            {
                var encrypted = File.ReadAllBytes(SecretsPath);
                var plain = ProtectedData.Unprotect(encrypted, null, DataProtectionScope.CurrentUser);
                var json = Encoding.UTF8.GetString(plain);
                return JsonSerializer.Deserialize<SecretsBlob>(json) ?? new SecretsBlob();
            }
        }
        catch
        {
        }
        return new SecretsBlob();
    }

    public static void SaveSecrets(SecretsBlob secrets)
    {
        Directory.CreateDirectory(AppDir);
        var json = JsonSerializer.Serialize(secrets);
        var plain = Encoding.UTF8.GetBytes(json);
        var encrypted = ProtectedData.Protect(plain, null, DataProtectionScope.CurrentUser);
        File.WriteAllBytes(SecretsPath, encrypted);
    }

    public static bool IsAutoStartEnabled()
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(RunKeyPath, false);
            return key?.GetValue(RunValueName) is string val && !string.IsNullOrWhiteSpace(val);
        }
        catch
        {
            return false;
        }
    }

    public static void SetAutoStart(bool enabled)
    {
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(RunKeyPath, true);
            if (key == null) return;
            if (enabled)
            {
                var exe = Environment.ProcessPath ?? Application.ExecutablePath;
                key.SetValue(RunValueName, $"\"{exe}\"");
            }
            else
            {
                key.DeleteValue(RunValueName, false);
            }
        }
        catch
        {
        }
    }
}

// MARK: - Providers

internal static class Providers
{
    private static readonly HttpClient Http = new()
    {
        Timeout = TimeSpan.FromSeconds(15)
    };

    private static string FormatCurrency(double amount, string currency = "USD")
    {
        var code = currency.ToUpperInvariant();
        if (code == "USD") return $"${amount:F2}";
        if (code == "CNY") return $"¥{amount:F2}";
        return $"{amount:F2} {code}";
    }

    private static string FormatResetCountdown(DateTimeOffset? target)
    {
        if (target == null) return "full";
        var diff = target.Value - DateTimeOffset.UtcNow;
        if (diff.TotalSeconds <= 0) return "resetting soon";
        if (diff.Days > 0) return $"resets in {diff.Days}d {diff.Hours}h";
        if (diff.Hours > 0) return $"resets in {diff.Hours}h {diff.Minutes}m";
        return $"resets in {Math.Max(1, diff.Minutes)}m";
    }

    private static DateTimeOffset MonthStartUtc()
    {
        var now = DateTimeOffset.UtcNow;
        return new DateTimeOffset(now.Year, now.Month, 1, 0, 0, 0, TimeSpan.Zero);
    }

    public static string? FindAgyBinary()
    {
        var profile = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
        var localApp = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        var candidates = new[]
        {
            Path.Combine(profile, ".local", "bin", "agy.exe"),
            Path.Combine(profile, ".local", "bin", "agy.cmd"),
            Path.Combine(profile, ".local", "bin", "agy"),
            Path.Combine(profile, ".antigravity", "bin", "agy.exe"),
            Path.Combine(localApp, "Programs", "Antigravity", "agy.exe"),
            Path.Combine(localApp, "agy", "agy.exe"),
        };

        foreach (var c in candidates)
        {
            if (File.Exists(c)) return c;
        }

        var pathEnv = Environment.GetEnvironmentVariable("PATH") ?? "";
        foreach (var dir in pathEnv.Split(';', StringSplitOptions.RemoveEmptyEntries))
        {
            var trimmed = dir.Trim();
            foreach (var name in new[] { "agy.exe", "agy.cmd", "agy.bat" })
            {
                try
                {
                    var full = Path.Combine(trimmed, name);
                    if (File.Exists(full)) return full;
                }
                catch
                {
                }
            }
        }
        return null;
    }

    public static async Task<ProviderSection> FetchAntigravityAsync()
    {
        var agyPath = FindAgyBinary();
        if (agyPath == null)
        {
            return new ProviderSection("antigravity", "Antigravity", [], "Official agy CLI not found in PATH", false);
        }

        try
        {
            var psi = new ProcessStartInfo
            {
                FileName = agyPath,
                Arguments = "usage --json",
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                UseShellExecute = false,
                CreateNoWindow = true,
                StandardOutputEncoding = Encoding.UTF8,
                StandardErrorEncoding = Encoding.UTF8
            };

            using var proc = Process.Start(psi);
            if (proc == null)
            {
                return new ProviderSection("antigravity", "Antigravity", [], "Failed to launch agy CLI", false);
            }

            var outTask = proc.StandardOutput.ReadToEndAsync();
            var errTask = proc.StandardError.ReadToEndAsync();

            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(18));
            try
            {
                await proc.WaitForExitAsync(cts.Token).ConfigureAwait(false);
            }
            catch (OperationCanceledException)
            {
                try { proc.Kill(true); } catch { }
                return new ProviderSection("antigravity", "Antigravity", [], "Request timed out (18s)", false);
            }

            var stdout = (await outTask.ConfigureAwait(false)).Trim();
            var stderr = (await errTask.ConfigureAwait(false)).Trim();
            var combined = (stdout + " " + stderr).ToLowerInvariant();

            if (combined.Contains("not signed in") || combined.Contains("sign in") ||
                combined.Contains("unauthenticated") || combined.Contains("agy login"))
            {
                return new ProviderSection("antigravity", "Antigravity", [], "Sign in once via `agy login`.", true);
            }

            var brace = stdout.IndexOf('{');
            if (proc.ExitCode != 0 || brace < 0)
            {
                var msg = string.IsNullOrWhiteSpace(stderr) ? "Could not parse agy usage" : stderr[..Math.Min(120, stderr.Length)];
                return new ProviderSection("antigravity", "Antigravity", [], msg, false);
            }

            using var doc = JsonDocument.Parse(stdout[brace..]);
            if (!doc.RootElement.TryGetProperty("command", out var cmd) ||
                !cmd.TryGetProperty("data", out var data) ||
                !data.TryGetProperty("groups", out var groups) ||
                groups.ValueKind != JsonValueKind.Array)
            {
                return new ProviderSection("antigravity", "Antigravity", [], "Unexpected agy JSON", false);
            }

            var metrics = new List<QuotaMetric>();
            foreach (var g in groups.EnumerateArray())
            {
                var groupName = g.TryGetProperty("name", out var gn) ? gn.GetString() ?? "Models" : "Models";
                if (!g.TryGetProperty("buckets", out var bucketsEl) || bucketsEl.ValueKind != JsonValueKind.Array)
                    continue;

                var shortGroup = groupName
                    .Replace(" Models", "")
                    .Replace(" models", "")
                    .Replace(" and ", "/");

                var bucketList = bucketsEl.EnumerateArray().OrderBy(b =>
                {
                    var id = b.TryGetProperty("id", out var idEl) ? idEl.GetString() ?? "" : "";
                    var w = b.TryGetProperty("window", out var wEl) ? (wEl.GetString() ?? "").ToLowerInvariant() : "";
                    return (w == "5h" || id.Contains("5h")) ? 0 : ((w == "weekly" || id.Contains("weekly")) ? 1 : 2);
                }).ToList();

                foreach (var b in bucketList)
                {
                    var id = b.TryGetProperty("id", out var idEl) ? idEl.GetString() ?? "" : "";
                    var bName = b.TryGetProperty("name", out var bnEl) ? bnEl.GetString() ?? id : id;
                    var w = b.TryGetProperty("window", out var wEl) ? (wEl.GetString() ?? "").ToLowerInvariant() : "";
                    var frac = b.TryGetProperty("remaining_fraction", out var rfEl) ? Math.Clamp(rfEl.GetDouble(), 0.0, 1.0) : 0.0;
                    var pct = (int)Math.Round(frac * 100.0);
                    var winLabel = (w == "5h" || id.Contains("5h")) ? "5-Hour" : ((w == "weekly" || id.Contains("weekly")) ? "Weekly" : bName);

                    DateTimeOffset? resetDate = null;
                    if (b.TryGetProperty("reset_time", out var rtEl) && rtEl.ValueKind == JsonValueKind.String)
                    {
                        var rtStr = rtEl.GetString();
                        if (!string.IsNullOrWhiteSpace(rtStr) && DateTimeOffset.TryParse(rtStr, out var parsed))
                            resetDate = parsed;
                    }

                    metrics.Add(new QuotaMetric(
                        $"agy-{id}",
                        $"{shortGroup} · {winLabel}",
                        pct,
                        frac,
                        $"{pct}%",
                        FormatResetCountdown(resetDate),
                        pct < 20
                    ));
                }
            }

            return new ProviderSection("antigravity", "Antigravity", metrics, null, false);
        }
        catch (Exception ex)
        {
            return new ProviderSection("antigravity", "Antigravity", [], ex.Message, false);
        }
    }

    private static async Task<(JsonDocument? Doc, string? Error)> GetJsonAsync(string url, Dictionary<string, string> headers)
    {
        try
        {
            using var req = new HttpRequestMessage(HttpMethod.Get, url);
            foreach (var (k, v) in headers)
            {
                if (k.Equals("Authorization", StringComparison.OrdinalIgnoreCase) && v.StartsWith("Bearer ", StringComparison.OrdinalIgnoreCase))
                {
                    req.Headers.Authorization = new AuthenticationHeaderValue("Bearer", v[7..]);
                }
                else
                {
                    req.Headers.TryAddWithoutValidation(k, v);
                }
            }

            using var resp = await Http.SendAsync(req).ConfigureAwait(false);
            if (!resp.IsSuccessStatusCode)
            {
                return (null, $"HTTP {(int)resp.StatusCode}");
            }

            var body = await resp.Content.ReadAsStringAsync().ConfigureAwait(false);
            return (JsonDocument.Parse(body), null);
        }
        catch (Exception ex)
        {
            return (null, ex.Message);
        }
    }

    public static async Task<ProviderSection> FetchOpenRouterAsync(string apiKey)
    {
        var (doc, err) = await GetJsonAsync("https://openrouter.ai/api/v1/auth/key", new()
        {
            ["Authorization"] = $"Bearer {apiKey}"
        }).ConfigureAwait(false);

        if (doc == null) return new ProviderSection("openrouter", "OpenRouter", [], err ?? "Request failed", false);
        using (doc)
        {
            if (!doc.RootElement.TryGetProperty("data", out var data))
                return new ProviderSection("openrouter", "OpenRouter", [], "Unexpected response", false);

            var usage = data.TryGetProperty("usage", out var u) && u.ValueKind == JsonValueKind.Number ? u.GetDouble() : 0.0;
            double? limitVal = data.TryGetProperty("limit", out var l) && l.ValueKind == JsonValueKind.Number ? l.GetDouble() : null;
            double? remainingVal = data.TryGetProperty("limit_remaining", out var r) && r.ValueKind == JsonValueKind.Number ? r.GetDouble() : null;

            if (limitVal.HasValue && limitVal.Value > 0)
            {
                var rem = remainingVal ?? Math.Max(0.0, limitVal.Value - usage);
                var frac = Math.Clamp(rem / limitVal.Value, 0.0, 1.0);
                var pct = (int)Math.Round(frac * 100.0);
                return new ProviderSection("openrouter", "OpenRouter",
                    [new QuotaMetric("or-credit", "Credit Remaining", pct, frac, $"{FormatCurrency(rem)} / {FormatCurrency(limitVal.Value)}", $"used {FormatCurrency(usage)}", pct < 20)],
                    null, false);
            }

            return new ProviderSection("openrouter", "OpenRouter",
                [new QuotaMetric("or-usage", "Total Spend", null, null, FormatCurrency(usage), "no key limit set", false)],
                null, false);
        }
    }

    public static async Task<ProviderSection> FetchOpenAIAsync(string adminKey, double monthlyBudget)
    {
        var startUnix = MonthStartUtc().ToUnixTimeSeconds();
        var url = $"https://api.openai.com/v1/organization/costs?start_time={startUnix}&bucket_width=1d&limit=31";
        var (doc, err) = await GetJsonAsync(url, new()
        {
            ["Authorization"] = $"Bearer {adminKey}"
        }).ConfigureAwait(false);

        if (doc == null)
        {
            var msg = err == "HTTP 403" ? "Requires Admin API key" : (err ?? "Request failed");
            return new ProviderSection("openai", "OpenAI API", [], msg, false);
        }

        using (doc)
        {
            double total = 0.0;
            if (doc.RootElement.TryGetProperty("data", out var buckets) && buckets.ValueKind == JsonValueKind.Array)
            {
                foreach (var b in buckets.EnumerateArray())
                {
                    if (!b.TryGetProperty("results", out var results) || results.ValueKind != JsonValueKind.Array) continue;
                    foreach (var r in results.EnumerateArray())
                    {
                        if (r.TryGetProperty("amount", out var amt) &&
                            amt.TryGetProperty("value", out var val) &&
                            val.ValueKind == JsonValueKind.Number)
                        {
                            total += val.GetDouble();
                        }
                    }
                }
            }

            var budget = Math.Max(0.01, monthlyBudget);
            var rem = Math.Max(0.0, budget - total);
            var frac = Math.Clamp(rem / budget, 0.0, 1.0);
            var pct = (int)Math.Round(frac * 100.0);
            return new ProviderSection("openai", "OpenAI API",
                [new QuotaMetric("openai-mtd", "Month Budget Left", pct, frac, $"{FormatCurrency(total)} / {FormatCurrency(budget)}", $"{FormatCurrency(rem)} left", pct < 20)],
                null, false);
        }
    }

    public static async Task<ProviderSection> FetchAnthropicAsync(string adminKey, double monthlyBudget)
    {
        var startIso = Uri.EscapeDataString(MonthStartUtc().ToString("yyyy-MM-ddTHH:mm:ssZ"));
        var url = $"https://api.anthropic.com/v1/organizations/cost_report?starting_at={startIso}&bucket_width=1d&limit=31";
        var (doc, err) = await GetJsonAsync(url, new()
        {
            ["x-api-key"] = adminKey,
            ["anthropic-version"] = "2023-06-01"
        }).ConfigureAwait(false);

        if (doc == null)
        {
            var msg = err == "HTTP 403" ? "Requires Admin API key" : (err ?? "Request failed");
            return new ProviderSection("anthropic", "Anthropic API", [], msg, false);
        }

        using (doc)
        {
            double totalCents = 0.0;
            if (doc.RootElement.TryGetProperty("data", out var buckets) && buckets.ValueKind == JsonValueKind.Array)
            {
                foreach (var b in buckets.EnumerateArray())
                {
                    if (!b.TryGetProperty("results", out var results) || results.ValueKind != JsonValueKind.Array) continue;
                    foreach (var r in results.EnumerateArray())
                    {
                        if (r.TryGetProperty("amount", out var amt))
                        {
                            if (amt.ValueKind == JsonValueKind.String && double.TryParse(amt.GetString(), System.Globalization.NumberStyles.Any, System.Globalization.CultureInfo.InvariantCulture, out var sVal))
                                totalCents += sVal;
                            else if (amt.ValueKind == JsonValueKind.Number)
                                totalCents += amt.GetDouble();
                        }
                    }
                }
            }

            var totalUsd = totalCents / 100.0;
            var budget = Math.Max(0.01, monthlyBudget);
            var rem = Math.Max(0.0, budget - totalUsd);
            var frac = Math.Clamp(rem / budget, 0.0, 1.0);
            var pct = (int)Math.Round(frac * 100.0);
            return new ProviderSection("anthropic", "Anthropic API",
                [new QuotaMetric("anthropic-mtd", "Month Budget Left", pct, frac, $"{FormatCurrency(totalUsd)} / {FormatCurrency(budget)}", $"{FormatCurrency(rem)} left", pct < 20)],
                null, false);
        }
    }

    public static async Task<ProviderSection> FetchDeepSeekAsync(string apiKey)
    {
        var (doc, err) = await GetJsonAsync("https://api.deepseek.com/user/balance", new()
        {
            ["Authorization"] = $"Bearer {apiKey}"
        }).ConfigureAwait(false);

        if (doc == null) return new ProviderSection("deepseek", "DeepSeek", [], err ?? "Request failed", false);
        using (doc)
        {
            if (!doc.RootElement.TryGetProperty("balance_infos", out var infos) || infos.ValueKind != JsonValueKind.Array || infos.GetArrayLength() == 0)
                return new ProviderSection("deepseek", "DeepSeek", [], "No balance data", false);

            var metrics = new List<QuotaMetric>();
            foreach (var info in infos.EnumerateArray())
            {
                var currency = info.TryGetProperty("currency", out var c) ? c.GetString() ?? "USD" : "USD";
                var total = ParseStrDouble(info, "total_balance");
                var topped = ParseStrDouble(info, "topped_up_balance");
                var granted = ParseStrDouble(info, "granted_balance");
                metrics.Add(new QuotaMetric(
                    $"ds-{currency}",
                    $"Balance ({currency})",
                    null,
                    null,
                    FormatCurrency(total, currency),
                    $"topped {FormatCurrency(topped, currency)} · bonus {FormatCurrency(granted, currency)}",
                    total < 1.0
                ));
            }
            return new ProviderSection("deepseek", "DeepSeek", metrics, null, false);
        }
    }

    private static double ParseStrDouble(JsonElement el, string prop)
    {
        if (!el.TryGetProperty(prop, out var v)) return 0.0;
        if (v.ValueKind == JsonValueKind.Number) return v.GetDouble();
        if (v.ValueKind == JsonValueKind.String &&
            double.TryParse(v.GetString(), System.Globalization.NumberStyles.Any, System.Globalization.CultureInfo.InvariantCulture, out var parsed))
            return parsed;
        return 0.0;
    }
}

// MARK: - Theme helper

internal sealed record ThemePalette(
    bool IsDark,
    Color Bg,
    Color Surface,
    Color Border,
    Color Text,
    Color Muted,
    Color Track,
    Color Ok,
    Color Warn,
    Color Danger,
    Color ButtonBg,
    Color ButtonFg
)
{
    public static ThemePalette Detect()
    {
        bool isDark = true;
        try
        {
            using var key = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
            if (key?.GetValue("AppsUseLightTheme") is int v)
                isDark = v == 0;
        }
        catch
        {
        }

        if (isDark)
        {
            return new ThemePalette(
                true,
                Color.FromArgb(22, 23, 29),
                Color.FromArgb(30, 32, 41),
                Color.FromArgb(52, 56, 70),
                Color.FromArgb(243, 244, 246),
                Color.FromArgb(154, 161, 178),
                Color.FromArgb(48, 52, 64),
                Color.FromArgb(34, 197, 94),
                Color.FromArgb(249, 115, 22),
                Color.FromArgb(239, 68, 68),
                Color.FromArgb(243, 244, 246),
                Color.FromArgb(15, 16, 20)
            );
        }

        return new ThemePalette(
            false,
            Color.FromArgb(255, 255, 255),
            Color.FromArgb(244, 245, 247),
            Color.FromArgb(222, 225, 232),
            Color.FromArgb(17, 19, 24),
            Color.FromArgb(95, 101, 116),
            Color.FromArgb(228, 231, 236),
            Color.FromArgb(21, 128, 61),
            Color.FromArgb(194, 65, 12),
            Color.FromArgb(185, 28, 28),
            Color.FromArgb(17, 19, 24),
            Color.FromArgb(255, 255, 255)
        );
    }

    public Color BarColor(int percent) => percent >= 50 ? Ok : (percent >= 20 ? Warn : Danger);
}

// MARK: - Gauge Icon Generator

internal static class IconFactory
{
    [DllImport("user32.dll", CharSet = CharSet.Auto)]
    private static extern bool DestroyIcon(IntPtr handle);

    public static Icon CreateGaugeIcon(int? lowestPercent, bool isDark)
    {
        using var bmp = new Bitmap(32, 32);
        using (var g = Graphics.FromImage(bmp))
        {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.Clear(Color.Transparent);

            var trackColor = isDark ? Color.FromArgb(90, 255, 255, 255) : Color.FromArgb(80, 0, 0, 0);
            var activeColor = lowestPercent switch
            {
                null => isDark ? Color.White : Color.FromArgb(17, 19, 24),
                >= 50 => Color.FromArgb(34, 197, 94),
                >= 20 => Color.FromArgb(249, 115, 22),
                _ => Color.FromArgb(239, 68, 68)
            };

            var rect = new RectangleF(4, 5, 24, 24);
            using var trackPen = new Pen(trackColor, 3.6f) { StartCap = LineCap.Round, EndCap = LineCap.Round };
            g.DrawArc(trackPen, rect, 145, 250);

            float pct = Math.Clamp((lowestPercent ?? 70) / 100f, 0.08f, 1f);
            using var activePen = new Pen(activeColor, 3.6f) { StartCap = LineCap.Round, EndCap = LineCap.Round };
            g.DrawArc(activePen, rect, 145, 250f * pct);

            double angleRad = (145.0 + 250.0 * pct) * Math.PI / 180.0;
            float cx = 16f, cy = 17f;
            float nx = cx + (float)(Math.Cos(angleRad) * 8.5);
            float ny = cy + (float)(Math.Sin(angleRad) * 8.5);
            var needleColor = isDark ? Color.White : Color.FromArgb(17, 19, 24);
            using var needlePen = new Pen(needleColor, 2.8f) { StartCap = LineCap.Round, EndCap = LineCap.Round };
            g.DrawLine(needlePen, cx, cy, nx, ny);
        }

        IntPtr hIcon = bmp.GetHicon();
        try
        {
            using var tmp = Icon.FromHandle(hIcon);
            return (Icon)tmp.Clone();
        }
        finally
        {
            DestroyIcon(hIcon);
        }
    }
}

// MARK: - Progress Bar Control

internal sealed class QuotaBarControl : Control
{
    public double Fraction { get; set; }
    public Color FillColor { get; set; } = Color.Green;
    public Color TrackColor { get; set; } = Color.LightGray;

    public QuotaBarControl()
    {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
        Height = 6;
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        var g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.Clear(Parent?.BackColor ?? BackColor);

        var rect = new RectangleF(0, 0, Math.Max(1, Width - 1), Math.Max(1, Height - 1));
        using (var trackBrush = new SolidBrush(TrackColor))
        {
            g.FillRoundedRect(trackBrush, rect, rect.Height / 2f);
        }

        var w = Math.Max(0f, (float)Math.Clamp(Fraction, 0.0, 1.0) * rect.Width);
        if (w > 1f)
        {
            var fillRect = new RectangleF(0, 0, w, rect.Height);
            using var fillBrush = new SolidBrush(FillColor);
            g.FillRoundedRect(fillBrush, fillRect, rect.Height / 2f);
        }
    }
}

internal static class GraphicsExtensions
{
    public static void FillRoundedRect(this Graphics g, Brush brush, RectangleF rect, float radius)
    {
        float d = Math.Min(radius * 2f, Math.Min(rect.Width, rect.Height));
        using var path = new GraphicsPath();
        path.AddArc(rect.X, rect.Y, d, d, 180, 90);
        path.AddArc(rect.Right - d, rect.Y, d, d, 270, 90);
        path.AddArc(rect.Right - d, rect.Bottom - d, d, d, 0, 90);
        path.AddArc(rect.X, rect.Bottom - d, d, d, 90, 90);
        path.CloseFigure();
        g.FillPath(brush, path);
    }
}

// MARK: - Floating Popup Form

internal sealed class QuotaPopupForm : Form
{
    private readonly Action _onRefresh;
    private readonly Action _onSaveSettings;
    private readonly Action _onQuit;
    private readonly Func<AppSettings> _getSettings;
    private readonly Func<SecretsBlob> _getSecrets;
    private readonly Panel _contentHost = new();
    private bool _showingSettings;
    private List<ProviderSection> _sections = [];
    private DateTime? _lastUpdated;
    private bool _isLoading;
    private ThemePalette _palette = ThemePalette.Detect();

    private TextBox? _tbOpenRouter;
    private TextBox? _tbOpenAI;
    private TextBox? _tbOpenAIBudget;
    private TextBox? _tbAnthropic;
    private TextBox? _tbAnthropicBudget;
    private TextBox? _tbDeepSeek;
    private ComboBox? _cbRefresh;
    private CheckBox? _chkAlerts;
    private CheckBox? _chkStartup;

    public QuotaPopupForm(
        Func<AppSettings> getSettings,
        Func<SecretsBlob> getSecrets,
        Action onRefresh,
        Action onSaveSettings,
        Action onQuit)
    {
        _getSettings = getSettings;
        _getSecrets = getSecrets;
        _onRefresh = onRefresh;
        _onSaveSettings = onSaveSettings;
        _onQuit = onQuit;

        FormBorderStyle = FormBorderStyle.None;
        ShowInTaskbar = false;
        TopMost = true;
        StartPosition = FormStartPosition.Manual;
        KeyPreview = true;
        Width = 312;
        Height = 320;

        _contentHost.Dock = DockStyle.Fill;
        _contentHost.AutoScroll = true;
        _contentHost.Padding = new Padding(14);
        Controls.Add(_contentHost);

        KeyDown += (_, e) =>
        {
            if (e.KeyCode == Keys.Escape) Hide();
        };
        Deactivate += (_, _) =>
        {
            if (!_showingSettings) Hide();
        };
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        base.OnPaint(e);
        using var pen = new Pen(_palette.Border, 1);
        e.Graphics.DrawRectangle(pen, 0, 0, Width - 1, Height - 1);
    }

    public void UpdateData(List<ProviderSection> sections, DateTime? lastUpdated, bool isLoading)
    {
        _sections = sections;
        _lastUpdated = lastUpdated;
        _isLoading = isLoading;
        if (!_showingSettings)
            RenderMain();
    }

    public void ShowNearTray()
    {
        _palette = ThemePalette.Detect();
        _showingSettings = false;
        RenderMain();
        PositionNearTray();
        Show();
        Activate();
    }

    private void PositionNearTray()
    {
        var wa = Screen.PrimaryScreen?.WorkingArea ?? new Rectangle(0, 0, 1280, 720);
        Left = Math.Max(wa.Left + 8, wa.Right - Width - 10);
        Top = Math.Max(wa.Top + 8, wa.Bottom - Height - 10);
    }

    private void ApplyPalette()
    {
        BackColor = _palette.Bg;
        ForeColor = _palette.Text;
        _contentHost.BackColor = _palette.Bg;
        Invalidate();
    }

    private Button MakeSmallButton(string text, EventHandler click, bool primary = false)
    {
        var btn = new Button
        {
            Text = text,
            AutoSize = true,
            FlatStyle = FlatStyle.Flat,
            Font = new Font("Segoe UI", 8.25f, primary ? FontStyle.Bold : FontStyle.Regular),
            BackColor = primary ? _palette.ButtonBg : _palette.Surface,
            ForeColor = primary ? _palette.ButtonFg : _palette.Text,
            Padding = new Padding(6, 2, 6, 2),
            Cursor = Cursors.Hand,
            Margin = new Padding(4, 0, 0, 0)
        };
        btn.FlatAppearance.BorderColor = primary ? _palette.ButtonBg : _palette.Border;
        btn.FlatAppearance.BorderSize = 1;
        btn.Click += click;
        return btn;
    }

    private void RenderMain()
    {
        ApplyPalette();
        _contentHost.SuspendLayout();
        _contentHost.Controls.Clear();

        var innerWidth = Width - 28;
        int y = 0;

        // Header
        var title = new Label
        {
            Text = "QuotaBar",
            Font = new Font("Segoe UI", 10.5f, FontStyle.Bold),
            ForeColor = _palette.Text,
            AutoSize = true,
            Location = new Point(0, y + 2)
        };
        _contentHost.Controls.Add(title);

        var updatedText = _isLoading ? "updating…" : (_lastUpdated.HasValue ? _lastUpdated.Value.ToString("HH:mm") : "—");
        var timeLbl = new Label
        {
            Text = updatedText,
            Font = new Font("Cascadia Mono", 8f),
            ForeColor = _palette.Muted,
            AutoSize = true,
            Location = new Point(82, y + 5)
        };
        _contentHost.Controls.Add(timeLbl);

        var btnRefresh = MakeSmallButton("↻", (_, _) => _onRefresh());
        var btnSettings = MakeSmallButton("Settings", (_, _) => { _showingSettings = true; RenderSettings(); });
        btnSettings.Location = new Point(innerWidth - btnSettings.PreferredSize.Width, y);
        btnRefresh.Location = new Point(btnSettings.Left - btnRefresh.PreferredSize.Width - 4, y);
        _contentHost.Controls.Add(btnRefresh);
        _contentHost.Controls.Add(btnSettings);

        y += 30;
        var sep = new Panel { BackColor = _palette.Border, Location = new Point(0, y), Size = new Size(innerWidth, 1) };
        _contentHost.Controls.Add(sep);
        y += 10;

        if (_sections.Count == 0)
        {
            var empty = new Label
            {
                Text = _isLoading ? "Checking quotas…" : "No providers configured yet.",
                ForeColor = _palette.Muted,
                Font = new Font("Segoe UI", 8.5f),
                AutoSize = false,
                Size = new Size(innerWidth, 32),
                Location = new Point(0, y)
            };
            _contentHost.Controls.Add(empty);
            y += 36;
        }
        else
        {
            foreach (var sec in _sections)
            {
                var grp = new Label
                {
                    Text = sec.Name.ToUpperInvariant(),
                    Font = new Font("Segoe UI", 7.25f, FontStyle.Bold),
                    ForeColor = _palette.Muted,
                    AutoSize = true,
                    Location = new Point(0, y)
                };
                _contentHost.Controls.Add(grp);
                y += 18;

                if (!string.IsNullOrWhiteSpace(sec.Error))
                {
                    var errLbl = new Label
                    {
                        Text = sec.Error,
                        Font = new Font("Segoe UI", 8f),
                        ForeColor = sec.NeedsLogin ? _palette.Warn : _palette.Muted,
                        AutoSize = false,
                        Size = new Size(innerWidth, 28),
                        Location = new Point(0, y)
                    };
                    _contentHost.Controls.Add(errLbl);
                    y += 30;
                    continue;
                }

                foreach (var m in sec.Metrics)
                {
                    var left = new Label
                    {
                        Text = m.Label,
                        Font = new Font("Segoe UI", 8.5f),
                        ForeColor = _palette.Text,
                        AutoSize = true,
                        Location = new Point(0, y)
                    };
                    _contentHost.Controls.Add(left);

                    var valColor = m.Percent.HasValue && m.Percent.Value < 20
                        ? _palette.Danger
                        : (m.IsWarning ? _palette.Danger : _palette.Text);
                    var right = new Label
                    {
                        Text = m.PrimaryValue,
                        Font = new Font("Segoe UI", 8.5f, FontStyle.Bold),
                        ForeColor = valColor,
                        AutoSize = true
                    };
                    right.Location = new Point(innerWidth - right.PreferredSize.Width, y);
                    _contentHost.Controls.Add(right);
                    y += 19;

                    if (m.Fraction.HasValue)
                    {
                        var bar = new QuotaBarControl
                        {
                            Location = new Point(0, y),
                            Size = new Size(innerWidth, 6),
                            Fraction = m.Fraction.Value,
                            TrackColor = _palette.Track,
                            FillColor = m.Percent.HasValue ? _palette.BarColor(m.Percent.Value) : _palette.Ok
                        };
                        _contentHost.Controls.Add(bar);
                        y += 9;
                    }

                    var sub = new Label
                    {
                        Text = m.Subtitle,
                        Font = new Font("Segoe UI", 7.5f),
                        ForeColor = _palette.Muted,
                        AutoSize = true
                    };
                    sub.Location = new Point(innerWidth - sub.PreferredSize.Width, y);
                    _contentHost.Controls.Add(sub);
                    y += 18;
                }

                y += 6;
            }
        }

        // Footer
        var footSep = new Panel { BackColor = _palette.Border, Location = new Point(0, y), Size = new Size(innerWidth, 1) };
        _contentHost.Controls.Add(footSep);
        y += 8;

        var verLbl = new Label
        {
            Text = "v1.1.0 · DPAPI encrypted",
            Font = new Font("Cascadia Mono", 7.25f),
            ForeColor = _palette.Muted,
            AutoSize = true,
            Location = new Point(0, y + 4)
        };
        _contentHost.Controls.Add(verLbl);

        var btnQuit = MakeSmallButton("Quit", (_, _) => _onQuit());
        btnQuit.Location = new Point(innerWidth - btnQuit.PreferredSize.Width, y);
        _contentHost.Controls.Add(btnQuit);
        y += 30;

        Height = Math.Clamp(y + 28, 160, 620);
        PositionNearTray();
        _contentHost.ResumeLayout();
    }

    private Label AddFieldLabel(string text, ref int y)
    {
        var lbl = new Label
        {
            Text = text,
            Font = new Font("Segoe UI", 8f, FontStyle.Bold),
            ForeColor = _palette.Muted,
            AutoSize = true,
            Location = new Point(0, y)
        };
        _contentHost.Controls.Add(lbl);
        y += 17;
        return lbl;
    }

    private TextBox AddTextBox(string value, int width, ref int y, bool secret = false)
    {
        var tb = new TextBox
        {
            Text = value,
            UseSystemPasswordChar = secret,
            BackColor = _palette.Surface,
            ForeColor = _palette.Text,
            BorderStyle = BorderStyle.FixedSingle,
            Font = new Font("Cascadia Mono", 8.25f),
            Location = new Point(0, y),
            Size = new Size(width, 23)
        };
        _contentHost.Controls.Add(tb);
        y += 28;
        return tb;
    }

    private void RenderSettings()
    {
        ApplyPalette();
        _contentHost.SuspendLayout();
        _contentHost.Controls.Clear();

        var settings = _getSettings();
        var secrets = _getSecrets();
        var innerWidth = Width - 28;
        int y = 0;

        var title = new Label
        {
            Text = "Settings",
            Font = new Font("Segoe UI", 10.5f, FontStyle.Bold),
            ForeColor = _palette.Text,
            AutoSize = true,
            Location = new Point(0, y + 2)
        };
        _contentHost.Controls.Add(title);

        var btnBack = MakeSmallButton("Back", (_, _) => { _showingSettings = false; RenderMain(); });
        btnBack.Location = new Point(innerWidth - btnBack.PreferredSize.Width, y);
        _contentHost.Controls.Add(btnBack);
        y += 30;

        var sep = new Panel { BackColor = _palette.Border, Location = new Point(0, y), Size = new Size(innerWidth, 1) };
        _contentHost.Controls.Add(sep);
        y += 10;

        AddFieldLabel("Auto-refresh interval", ref y);
        _cbRefresh = new ComboBox
        {
            DropDownStyle = ComboBoxStyle.DropDownList,
            BackColor = _palette.Surface,
            ForeColor = _palette.Text,
            Location = new Point(0, y),
            Size = new Size(innerWidth, 24)
        };
        _cbRefresh.Items.AddRange(["1 minute", "5 minutes", "15 minutes", "Manual (Off)"]);
        _cbRefresh.SelectedIndex = settings.RefreshIntervalSeconds switch
        {
            60 => 0,
            300 => 1,
            900 => 2,
            _ => 3
        };
        _contentHost.Controls.Add(_cbRefresh);
        y += 30;

        _chkAlerts = new CheckBox
        {
            Text = "Low-quota alerts (< 20%)",
            Checked = settings.LowQuotaAlerts,
            ForeColor = _palette.Text,
            Font = new Font("Segoe UI", 8.5f),
            AutoSize = true,
            Location = new Point(0, y)
        };
        _contentHost.Controls.Add(_chkAlerts);
        y += 22;

        _chkStartup = new CheckBox
        {
            Text = "Start QuotaBar with Windows",
            Checked = LocalStore.IsAutoStartEnabled(),
            ForeColor = _palette.Text,
            Font = new Font("Segoe UI", 8.5f),
            AutoSize = true,
            Location = new Point(0, y)
        };
        _contentHost.Controls.Add(_chkStartup);
        y += 28;

        AddFieldLabel("OpenRouter API key", ref y);
        _tbOpenRouter = AddTextBox(secrets.OpenRouterKey, innerWidth, ref y, true);

        AddFieldLabel("OpenAI Admin API key", ref y);
        _tbOpenAI = AddTextBox(secrets.OpenAIAdminKey, innerWidth, ref y, true);
        AddFieldLabel("OpenAI monthly budget (USD)", ref y);
        _tbOpenAIBudget = AddTextBox(settings.OpenAIBudget.ToString("0.##"), innerWidth, ref y);

        AddFieldLabel("Anthropic Admin API key", ref y);
        _tbAnthropic = AddTextBox(secrets.AnthropicAdminKey, innerWidth, ref y, true);
        AddFieldLabel("Anthropic monthly budget (USD)", ref y);
        _tbAnthropicBudget = AddTextBox(settings.AnthropicBudget.ToString("0.##"), innerWidth, ref y);

        AddFieldLabel("DeepSeek API key", ref y);
        _tbDeepSeek = AddTextBox(secrets.DeepSeekKey, innerWidth, ref y, true);

        var note = new Label
        {
            Text = "Keys are encrypted with Windows DPAPI (CurrentUser).",
            Font = new Font("Segoe UI", 7.25f),
            ForeColor = _palette.Muted,
            AutoSize = false,
            Size = new Size(innerWidth, 18),
            Location = new Point(0, y)
        };
        _contentHost.Controls.Add(note);
        y += 22;

        var btnSave = MakeSmallButton("Save & Refresh", (_, _) => SaveFromUi(), true);
        btnSave.Size = new Size(innerWidth, 30);
        btnSave.Location = new Point(0, y);
        _contentHost.Controls.Add(btnSave);
        y += 38;

        Height = Math.Clamp(y + 28, 300, 620);
        PositionNearTray();
        _contentHost.ResumeLayout();
    }

    private void SaveFromUi()
    {
        var settings = _getSettings();
        settings.RefreshIntervalSeconds = _cbRefresh?.SelectedIndex switch
        {
            0 => 60,
            1 => 300,
            2 => 900,
            _ => 0
        };
        settings.LowQuotaAlerts = _chkAlerts?.Checked ?? true;
        if (double.TryParse(_tbOpenAIBudget?.Text.Trim(), out var oa) && oa > 0) settings.OpenAIBudget = oa;
        if (double.TryParse(_tbAnthropicBudget?.Text.Trim(), out var an) && an > 0) settings.AnthropicBudget = an;
        LocalStore.SaveSettings(settings);

        var secrets = new SecretsBlob
        {
            OpenRouterKey = _tbOpenRouter?.Text.Trim() ?? "",
            OpenAIAdminKey = _tbOpenAI?.Text.Trim() ?? "",
            AnthropicAdminKey = _tbAnthropic?.Text.Trim() ?? "",
            DeepSeekKey = _tbDeepSeek?.Text.Trim() ?? ""
        };
        LocalStore.SaveSecrets(secrets);
        LocalStore.SetAutoStart(_chkStartup?.Checked ?? false);

        _showingSettings = false;
        _onSaveSettings();
    }
}

// MARK: - Tray Application Context

internal sealed class TrayAppContext : ApplicationContext
{
    private readonly NotifyIcon _tray;
    private readonly QuotaPopupForm _popup;
    private readonly System.Windows.Forms.Timer _timer;
    private readonly HashSet<string> _notifiedLowIds = [];
    private AppSettings _settings;
    private SecretsBlob _secrets;
    private List<ProviderSection> _sections = [];
    private DateTime? _lastUpdated;
    private bool _isLoading;

    public TrayAppContext()
    {
        _settings = LocalStore.LoadSettings();
        _secrets = LocalStore.LoadSecrets();

        _popup = new QuotaPopupForm(
            () => _settings,
            () => _secrets,
            () => _ = RefreshAsync(),
            OnSettingsSaved,
            ExitApp
        );

        var menu = new ContextMenuStrip();
        menu.Items.Add("Open QuotaBar", null, (_, _) => ShowPopup());
        menu.Items.Add("Refresh Now", null, (_, _) => _ = RefreshAsync());
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Quit", null, (_, _) => ExitApp());

        var palette = ThemePalette.Detect();
        _tray = new NotifyIcon
        {
            Text = "QuotaBar — AI Quotas & API Spend",
            Icon = IconFactory.CreateGaugeIcon(null, palette.IsDark),
            ContextMenuStrip = menu,
            Visible = true
        };
        _tray.MouseClick += (_, e) =>
        {
            if (e.Button == MouseButtons.Left)
            {
                if (_popup.Visible) _popup.Hide();
                else ShowPopup();
            }
        };

        _timer = new System.Windows.Forms.Timer();
        _timer.Tick += (_, _) => _ = RefreshAsync();
        ConfigureTimer();

        _ = RefreshAsync();
    }

    private void ShowPopup()
    {
        _popup.ShowNearTray();
        if (!_lastUpdated.HasValue || (DateTime.Now - _lastUpdated.Value).TotalSeconds > 30)
        {
            _ = RefreshAsync();
        }
    }

    private void OnSettingsSaved()
    {
        _settings = LocalStore.LoadSettings();
        _secrets = LocalStore.LoadSecrets();
        ConfigureTimer();
        _ = RefreshAsync();
    }

    private void ConfigureTimer()
    {
        _timer.Stop();
        if (_settings.RefreshIntervalSeconds > 0)
        {
            _timer.Interval = _settings.RefreshIntervalSeconds * 1000;
            _timer.Start();
        }
    }

    private async Task RefreshAsync()
    {
        if (_isLoading) return;
        _isLoading = true;
        _popup.UpdateData(_sections, _lastUpdated, true);

        try
        {
            var tasks = new List<Task<ProviderSection>> { Providers.FetchAntigravityAsync() };
            if (!string.IsNullOrWhiteSpace(_secrets.OpenRouterKey))
                tasks.Add(Providers.FetchOpenRouterAsync(_secrets.OpenRouterKey));
            if (!string.IsNullOrWhiteSpace(_secrets.OpenAIAdminKey))
                tasks.Add(Providers.FetchOpenAIAsync(_secrets.OpenAIAdminKey, _settings.OpenAIBudget));
            if (!string.IsNullOrWhiteSpace(_secrets.AnthropicAdminKey))
                tasks.Add(Providers.FetchAnthropicAsync(_secrets.AnthropicAdminKey, _settings.AnthropicBudget));
            if (!string.IsNullOrWhiteSpace(_secrets.DeepSeekKey))
                tasks.Add(Providers.FetchDeepSeekAsync(_secrets.DeepSeekKey));

            var results = await Task.WhenAll(tasks).ConfigureAwait(true);
            _sections = results.ToList();
            _lastUpdated = DateTime.Now;

            UpdateTrayVisual();
            CheckLowQuotaAlerts(_sections);
        }
        finally
        {
            _isLoading = false;
            _popup.UpdateData(_sections, _lastUpdated, false);
        }
    }

    private void UpdateTrayVisual()
    {
        int? lowest = null;
        foreach (var sec in _sections)
        {
            foreach (var m in sec.Metrics)
            {
                if (m.Percent.HasValue)
                    lowest = lowest.HasValue ? Math.Min(lowest.Value, m.Percent.Value) : m.Percent.Value;
            }
        }

        var palette = ThemePalette.Detect();
        var oldIcon = _tray.Icon;
        _tray.Icon = IconFactory.CreateGaugeIcon(lowest, palette.IsDark);
        oldIcon?.Dispose();

        var tooltip = lowest.HasValue ? $"QuotaBar — lowest: {lowest.Value}%" : "QuotaBar — AI Quotas & API Spend";
        _tray.Text = tooltip.Length > 63 ? tooltip[..63] : tooltip;
    }

    private void CheckLowQuotaAlerts(List<ProviderSection> sections)
    {
        if (!_settings.LowQuotaAlerts) return;
        foreach (var sec in sections)
        {
            foreach (var m in sec.Metrics)
            {
                if (m.Percent.HasValue && m.Percent.Value < 20)
                {
                    if (_notifiedLowIds.Add(m.Id))
                    {
                        _tray.ShowBalloonTip(5000, "QuotaBar: Low Quota", $"{sec.Name} — {m.Label}: {m.PrimaryValue} left", ToolTipIcon.Warning);
                    }
                }
                else
                {
                    _notifiedLowIds.Remove(m.Id);
                }
            }
        }
    }

    private void ExitApp()
    {
        _timer.Stop();
        _tray.Visible = false;
        _tray.Dispose();
        _popup.Dispose();
        Application.Exit();
    }
}
