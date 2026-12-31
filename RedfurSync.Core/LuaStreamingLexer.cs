using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;
using System.Threading;

namespace RedfurSync;

internal enum LuaTokenKind
{
    Eof,
    LeftBrace,
    RightBrace,
    LeftBracket,
    RightBracket,
    Equals,
    Comma,
    String,
    Number,
    Identifier,
    Other,
}

/// <summary>
/// Streaming, constant-memory tokenizer for ESO Lua SavedVariables files.
/// Uses a 32 KB char buffer (64 KB, below LOH threshold) so 20–100 MB single-line minified files
/// (ESO Live format), Allman multi-line files, K&amp;R files, and inline tables all parse identically
/// without allocating whole lines or files on the managed heap.
/// </summary>
internal sealed class LuaSavedVarsTokenizer : IDisposable
{
    private const int BufferSize = 32 * 1024;
    private readonly FileStream _stream;
    private readonly StreamReader _reader;
    private readonly char[] _buffer = new char[BufferSize];
    private int _bufPos;
    private int _bufLen;
    private bool _eof;
    private readonly StringBuilder _sb = new(128);
    private readonly CancellationToken _cancellationToken;
    private int _tokenCount;
    private bool _hasPeeked;
    private LuaTokenKind _peekKind;
    private string _peekText = string.Empty;

    public LuaTokenKind CurrentKind { get; private set; }
    public string CurrentText { get; private set; } = string.Empty;

    public LuaSavedVarsTokenizer(string filePath, CancellationToken cancellationToken = default)
    {
        _cancellationToken = cancellationToken;
        _stream = new FileStream(
            filePath,
            FileMode.Open,
            FileAccess.Read,
            FileShare.ReadWrite | FileShare.Delete,
            BufferSize,
            FileOptions.SequentialScan);
        _reader = new StreamReader(_stream, Encoding.UTF8, detectEncodingFromByteOrderMarks: true, BufferSize);
    }

    private bool FillBuffer()
    {
        if (_eof) return false;
        _bufPos = 0;
        _bufLen = _reader.Read(_buffer, 0, _buffer.Length);
        if (_bufLen == 0)
        {
            _eof = true;
            return false;
        }
        return true;
    }

    private int PeekChar()
    {
        if (_bufPos < _bufLen) return _buffer[_bufPos];
        return FillBuffer() ? _buffer[_bufPos] : -1;
    }

    private int ReadChar()
    {
        if (_bufPos < _bufLen) return _buffer[_bufPos++];
        return FillBuffer() ? _buffer[_bufPos++] : -1;
    }

    private void SkipWhitespaceAndComments()
    {
        while (true)
        {
            int ch = PeekChar();
            if (ch < 0) return;
            if (ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n' || ch == '\f' || ch == '\v')
            {
                ReadChar();
                continue;
            }
            if (ch == '-')
            {
                ReadChar();
                if (PeekChar() == '-')
                {
                    ReadChar();
                    // Check for long block comment --[[ ... ]] or --[=[ ... ]=]
                    if (PeekChar() == '[')
                    {
                        ReadChar();
                        int eqCount = 0;
                        while (PeekChar() == '=') { ReadChar(); eqCount++; }
                        if (PeekChar() == '[')
                        {
                            ReadChar();
                            SkipLongBracket(eqCount);
                            continue;
                        }
                    }
                    // Line comment until newline
                    int lc;
                    while ((lc = ReadChar()) >= 0 && lc != '\n' && lc != '\r') { }
                    continue;
                }
                // Single minus sign belongs to a negative number literal — handle in caller via pending char!
                _pendingMinus = true;
                return;
            }
            return;
        }
    }

    private bool _pendingMinus;

    private void SkipLongBracket(int eqCount)
    {
        int ch;
        while ((ch = ReadChar()) >= 0)
        {
            if (ch == ']')
            {
                int matched = 0;
                while (matched < eqCount && PeekChar() == '=') { ReadChar(); matched++; }
                if (matched == eqCount && PeekChar() == ']')
                {
                    ReadChar();
                    return;
                }
            }
        }
    }

    private string ReadLongBracketString(int eqCount)
    {
        _sb.Clear();
        bool first = true;
        int ch;
        while ((ch = ReadChar()) >= 0)
        {
            if (first)
            {
                first = false;
                if (ch == '\r')
                {
                    if (PeekChar() == '\n') ReadChar();
                    continue;
                }
                if (ch == '\n') continue;
            }
            if (ch == ']')
            {
                int matched = 0;
                while (matched < eqCount && PeekChar() == '=') { ReadChar(); matched++; }
                if (matched == eqCount && PeekChar() == ']')
                {
                    ReadChar();
                    return _sb.ToString();
                }
                _sb.Append(']');
                for (int i = 0; i < matched; i++) _sb.Append('=');
                continue;
            }
            _sb.Append((char)ch);
        }
        return _sb.ToString();
    }

    private string ReadQuotedString(char quote)
    {
        _sb.Clear();
        int ch;
        while ((ch = ReadChar()) >= 0)
        {
            if (ch == '\\')
            {
                int esc = ReadChar();
                if (esc < 0) break;
                _sb.Append(esc switch
                {
                    '\\' => '\\',
                    '"' => '"',
                    '\'' => '\'',
                    'n' => '\n',
                    'r' => '\r',
                    't' => '\t',
                    'a' => '\a',
                    'b' => '\b',
                    'f' => '\f',
                    'v' => '\v',
                    _ => (char)esc,
                });
                continue;
            }
            if (ch == quote)
            {
                return _sb.ToString();
            }
            _sb.Append((char)ch);
        }
        return _sb.ToString();
    }

    public LuaTokenKind PeekToken()
    {
        if (!_hasPeeked)
        {
            ReadNextTokenCore(out _peekKind, out _peekText);
            _hasPeeked = true;
        }
        return _peekKind;
    }

    public LuaTokenKind NextToken()
    {
        if (_hasPeeked)
        {
            CurrentKind = _peekKind;
            CurrentText = _peekText;
            _hasPeeked = false;
            return CurrentKind;
        }

        ReadNextTokenCore(out var kind, out var text);
        CurrentKind = kind;
        CurrentText = text;
        return CurrentKind;
    }

    private void ReadNextTokenCore(out LuaTokenKind kind, out string text)
    {
        if ((++_tokenCount & 0x3FF) == 0)
            _cancellationToken.ThrowIfCancellationRequested();

        _pendingMinus = false;
        SkipWhitespaceAndComments();

        if (_pendingMinus)
        {
            _pendingMinus = false;
            int next = PeekChar();
            if (next >= '0' && next <= '9')
            {
                text = ReadNumber(negative: true);
                kind = LuaTokenKind.Number;
                return;
            }
            text = "-";
            kind = LuaTokenKind.Other;
            return;
        }

        int ch = ReadChar();
        if (ch < 0)
        {
            text = string.Empty;
            kind = LuaTokenKind.Eof;
            return;
        }

        switch (ch)
        {
            case '{': text = "{"; kind = LuaTokenKind.LeftBrace; return;
            case '}': text = "}"; kind = LuaTokenKind.RightBrace; return;
            case '[':
                if (PeekChar() == '[')
                {
                    ReadChar();
                    text = ReadLongBracketString(0);
                    kind = LuaTokenKind.String;
                    return;
                }
                if (PeekChar() == '=')
                {
                    int eqCount = 0;
                    while (PeekChar() == '=') { ReadChar(); eqCount++; }
                    if (PeekChar() == '[')
                    {
                        ReadChar();
                        text = ReadLongBracketString(eqCount);
                        kind = LuaTokenKind.String;
                        return;
                    }
                    text = "[" + new string('=', eqCount);
                    kind = LuaTokenKind.Other;
                    return;
                }
                text = "[";
                kind = LuaTokenKind.LeftBracket;
                return;
            case ']': text = "]"; kind = LuaTokenKind.RightBracket; return;
            case '=': text = "="; kind = LuaTokenKind.Equals; return;
            case ',': text = ","; kind = LuaTokenKind.Comma; return;
            case '"':
            case '\'':
                text = ReadQuotedString((char)ch);
                kind = LuaTokenKind.String;
                return;
        }

        if (ch >= '0' && ch <= '9')
        {
            text = ReadNumber(negative: false, firstChar: (char)ch);
            kind = LuaTokenKind.Number;
            return;
        }

        if (IsIdentStart(ch))
        {
            _sb.Clear();
            _sb.Append((char)ch);
            while (true)
            {
                int p = PeekChar();
                if (p < 0 || !IsIdentPart(p)) break;
                _sb.Append((char)ReadChar());
            }
            text = _sb.ToString();
            kind = LuaTokenKind.Identifier;
            return;
        }

        text = ((char)ch).ToString();
        kind = LuaTokenKind.Other;
    }

    private string ReadNumber(bool negative, char? firstChar = null)
    {
        _sb.Clear();
        if (negative) _sb.Append('-');

        char lead;
        if (firstChar.HasValue)
        {
            lead = firstChar.Value;
        }
        else
        {
            int c = ReadChar();
            lead = c >= 0 ? (char)c : '0';
        }
        _sb.Append(lead);

        if (lead == '0' && (PeekChar() == 'x' || PeekChar() == 'X'))
        {
            _sb.Append((char)ReadChar());
            bool seenHexDot = false;
            bool seenHexExp = false;
            while (true)
            {
                int p = PeekChar();
                if ((p >= '0' && p <= '9') || (p >= 'a' && p <= 'f') || (p >= 'A' && p <= 'F'))
                {
                    _sb.Append((char)ReadChar());
                    continue;
                }
                if (p == '.' && !seenHexDot && !seenHexExp)
                {
                    seenHexDot = true;
                    _sb.Append((char)ReadChar());
                    continue;
                }
                if ((p == 'p' || p == 'P') && !seenHexExp)
                {
                    seenHexExp = true;
                    _sb.Append((char)ReadChar());
                    if (PeekChar() == '+' || PeekChar() == '-')
                        _sb.Append((char)ReadChar());
                    continue;
                }
                break;
            }
            return _sb.ToString();
        }

        bool seenDot = false;
        bool seenExp = false;
        while (true)
        {
            int p = PeekChar();
            if (p >= '0' && p <= '9')
            {
                _sb.Append((char)ReadChar());
                continue;
            }
            if (p == '.' && !seenDot && !seenExp)
            {
                seenDot = true;
                _sb.Append((char)ReadChar());
                continue;
            }
            if ((p == 'e' || p == 'E') && !seenExp)
            {
                seenExp = true;
                _sb.Append((char)ReadChar());
                if (PeekChar() == '+' || PeekChar() == '-')
                    _sb.Append((char)ReadChar());
                continue;
            }
            break;
        }
        return _sb.ToString();
    }

    private static bool IsIdentStart(int ch)
        => (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || ch == '_';

    private static bool IsIdentPart(int ch)
        => IsIdentStart(ch) || (ch >= '0' && ch <= '9');

    /// <summary>
    /// Reads a table key assuming CurrentKind is LeftBracket ([) or Identifier.
    /// Uses 1-token lookahead so bare array identifiers (true, false, nil) are never consumed
    /// before returning false. Advances past the key and '=' when matched, leaving CurrentKind
    /// positioned on the value token.
    /// </summary>
    public bool TryReadEntryKeyAndEquals(out string key, out bool isNumericKey)
    {
        key = string.Empty;
        isNumericKey = false;
        if (CurrentKind == LuaTokenKind.LeftBracket)
        {
            var peekKey = PeekToken();
            if (peekKey != LuaTokenKind.String && peekKey != LuaTokenKind.Number)
                return false;

            var k = NextToken();
            key = CurrentText;
            isNumericKey = k == LuaTokenKind.Number;

            if (PeekToken() != LuaTokenKind.RightBracket) return false;
            NextToken(); // consume ']'
            if (PeekToken() != LuaTokenKind.Equals) return false;
            NextToken(); // consume '='
            NextToken(); // position on value token
            return true;
        }
        if (CurrentKind == LuaTokenKind.Identifier)
        {
            if (PeekToken() != LuaTokenKind.Equals) return false;
            key = CurrentText;
            NextToken(); // consume '='
            NextToken(); // position on value token
            return true;
        }
        return false;
    }

    /// <summary>
    /// Assumes CurrentKind == LeftBrace. Consumes tokens until the matching RightBrace is consumed,
    /// leaving CurrentKind on RightBrace.
    /// </summary>
    public void SkipTableBody()
    {
        int depth = 1;
        while (depth > 0)
        {
            var k = NextToken();
            if (k == LuaTokenKind.Eof) return;
            if (k == LuaTokenKind.LeftBrace) depth++;
            else if (k == LuaTokenKind.RightBrace) depth--;
        }
    }

    /// <summary>
    /// Assumes CurrentKind is positioned at the start of a value (scalar or '{').
    /// Skips the entire value and leaves CurrentKind at its final token.
    /// </summary>
    public void SkipValue()
    {
        if (CurrentKind == LuaTokenKind.LeftBrace)
        {
            SkipTableBody();
        }
    }

    public void Dispose()
    {
        _reader.Dispose();
        _stream.Dispose();
    }
}

/// <summary>
/// High-performance, streaming Lua table reader for ESO SavedVariables files.
/// Supports ESO Live single-line minified files, Allman multi-line, K&amp;R, and inline table entries identically.
/// </summary>
public static class LuaStreamingReader
{
    public static List<KioskObservation> ReadKioskObservations(string filePath, CancellationToken cancellationToken = default)
    {
        var (kiosks, _, _) = ReadFileCore(filePath, wantKiosks: true, wantKnownGuilds: false, wantVacancies: false, cancellationToken);
        return kiosks;
    }

    public static Dictionary<int, string> ReadKnownTradingGuilds(string filePath, CancellationToken cancellationToken = default)
    {
        var (_, guilds, _) = ReadFileCore(filePath, wantKiosks: false, wantKnownGuilds: true, wantVacancies: false, cancellationToken);
        return guilds;
    }

    public static (List<KioskObservation> Kiosks, Dictionary<int, string> KnownGuilds) ReadKiosksAndKnownGuilds(string filePath, CancellationToken cancellationToken = default)
    {
        var (kiosks, guilds, _) = ReadFileCore(filePath, wantKiosks: true, wantKnownGuilds: true, wantVacancies: false, cancellationToken);
        return (kiosks, guilds);
    }

    public static (List<KioskObservation> Kiosks, Dictionary<int, string> KnownGuilds, List<PostFlipVacancyRecord> PostFlipVacancies) ReadKiosksKnownGuildsAndVacancies(string filePath, CancellationToken cancellationToken = default)
    {
        return ReadFileCore(filePath, wantKiosks: true, wantKnownGuilds: true, wantVacancies: true, cancellationToken);
    }

    private static readonly HashSet<string> MetadataParentKeys = new(StringComparer.Ordinal)
    {
        "audit",
        "domains",
        "categorySync",
    };

    private static bool IsInsideMetadataParent(Stack<string> pathStack)
    {
        foreach (var p in pathStack)
        {
            if (MetadataParentKeys.Contains(p)) return true;
        }
        return false;
    }

    private static (List<KioskObservation> Kiosks, Dictionary<int, string> KnownGuilds, List<PostFlipVacancyRecord> PostFlipVacancies) ReadFileCore(
        string filePath, bool wantKiosks, bool wantKnownGuilds, bool wantVacancies, CancellationToken cancellationToken)
    {
        cancellationToken.ThrowIfCancellationRequested();
        var byTrader = new Dictionary<string, KioskObservation>(StringComparer.OrdinalIgnoreCase);
        var byVacancyKey = new Dictionary<string, PostFlipVacancyRecord>(StringComparer.OrdinalIgnoreCase);
        var guilds = new Dictionary<int, string>();
        if (!File.Exists(filePath)) return (new List<KioskObservation>(), guilds, new List<PostFlipVacancyRecord>());

        try
        {
            using var tok = new LuaSavedVarsTokenizer(filePath, cancellationToken);
            var fields = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            var pathStack = new Stack<string>();
            tok.NextToken();

            while (tok.CurrentKind != LuaTokenKind.Eof)
            {
                if (tok.CurrentKind == LuaTokenKind.LeftBrace)
                {
                    pathStack.Push(string.Empty);
                    tok.NextToken();
                    continue;
                }
                if (tok.CurrentKind == LuaTokenKind.RightBrace)
                {
                    if (pathStack.Count > 0) pathStack.Pop();
                    tok.NextToken();
                    continue;
                }
                if (tok.CurrentKind == LuaTokenKind.LeftBracket || tok.CurrentKind == LuaTokenKind.Identifier)
                {
                    if (tok.TryReadEntryKeyAndEquals(out var key, out var isNumKey))
                    {
                        if (!isNumKey && tok.CurrentKind == LuaTokenKind.LeftBrace)
                        {
                            if (wantKiosks && string.Equals(key, "kiosks", StringComparison.OrdinalIgnoreCase) && !IsInsideMetadataParent(pathStack))
                            {
                                ParseKiosksTable(tok, fields, byTrader);
                                tok.NextToken();
                                continue;
                            }
                            if (wantVacancies && string.Equals(key, "postFlipVacancies", StringComparison.OrdinalIgnoreCase) && !IsInsideMetadataParent(pathStack))
                            {
                                ParseVacanciesTable(tok, fields, byVacancyKey);
                                tok.NextToken();
                                continue;
                            }
                            if (wantKnownGuilds && string.Equals(key, "knownTradingGuilds", StringComparison.OrdinalIgnoreCase) && !IsInsideMetadataParent(pathStack))
                            {
                                ParseKnownGuildsTable(tok, guilds);
                                tok.NextToken();
                                continue;
                            }
                            pathStack.Push(key);
                            tok.NextToken();
                            continue;
                        }
                        tok.SkipValue();
                    }
                }
                tok.NextToken();
            }
        }
        catch (OperationCanceledException)
        {
            throw;
        }
        catch (Exception ex)
        {
            System.Diagnostics.Debug.WriteLine($"[LuaStreamingReader] Error reading {filePath}: {ex.Message}");
        }

        return (new List<KioskObservation>(byTrader.Values), guilds, new List<PostFlipVacancyRecord>(byVacancyKey.Values));
    }

    internal static void ParseKiosksTable(
        LuaSavedVarsTokenizer tok,
        Dictionary<string, string> fields,
        Dictionary<string, KioskObservation> byTrader)
    {
        // tok is at '{' of ["kiosks"]
        tok.NextToken();
        while (tok.CurrentKind != LuaTokenKind.Eof && tok.CurrentKind != LuaTokenKind.RightBrace)
        {
            if (tok.CurrentKind == LuaTokenKind.Comma)
            {
                tok.NextToken();
                continue;
            }
            if ((tok.CurrentKind == LuaTokenKind.LeftBracket || tok.CurrentKind == LuaTokenKind.Identifier) &&
                tok.TryReadEntryKeyAndEquals(out var traderKey, out _))
            {
                if (tok.CurrentKind == LuaTokenKind.LeftBrace)
                {
                    ReadFlatStringFields(tok, fields);
                    var obs = MaterializeKiosk(traderKey, fields);
                    if (obs != null)
                    {
                        UpsertLatestKiosk(byTrader, obs);
                    }
                    tok.NextToken();
                    continue;
                }
                tok.SkipValue();
            }
            tok.NextToken();
        }
    }

    internal static void ParseVacanciesTable(
        LuaSavedVarsTokenizer tok,
        Dictionary<string, string> fields,
        Dictionary<string, PostFlipVacancyRecord> byVacancyKey)
    {
        tok.NextToken();
        while (tok.CurrentKind != LuaTokenKind.Eof && tok.CurrentKind != LuaTokenKind.RightBrace)
        {
            if (tok.CurrentKind == LuaTokenKind.Comma)
            {
                tok.NextToken();
                continue;
            }
            if ((tok.CurrentKind == LuaTokenKind.LeftBracket || tok.CurrentKind == LuaTokenKind.Identifier) &&
                tok.TryReadEntryKeyAndEquals(out var vacKey, out _))
            {
                if (tok.CurrentKind == LuaTokenKind.LeftBrace)
                {
                    ReadFlatStringFields(tok, fields);
                    var rec = MaterializePostFlipVacancy(vacKey, fields);
                    if (rec != null)
                    {
                        var mapKey = $"{rec.WeekStart}|{rec.Trader}";
                        if (!byVacancyKey.TryGetValue(mapKey, out var prev) ||
                            Math.Max(rec.ClaimedAt, rec.LastVacantAt) >= Math.Max(prev.ClaimedAt, prev.LastVacantAt))
                        {
                            byVacancyKey[mapKey] = rec;
                        }
                    }
                    tok.NextToken();
                    continue;
                }
                tok.SkipValue();
            }
            tok.NextToken();
        }
    }

    internal static void ParseKnownGuildsTable(LuaSavedVarsTokenizer tok, Dictionary<int, string> guilds)
    {
        tok.NextToken();
        while (tok.CurrentKind != LuaTokenKind.Eof && tok.CurrentKind != LuaTokenKind.RightBrace)
        {
            if (tok.CurrentKind == LuaTokenKind.Comma)
            {
                tok.NextToken();
                continue;
            }
            if (tok.CurrentKind == LuaTokenKind.LeftBracket &&
                tok.TryReadEntryKeyAndEquals(out var key, out var isNumKey))
            {
                if (isNumKey && int.TryParse(key, NumberStyles.Integer, CultureInfo.InvariantCulture, out int guildId) && guildId > 0)
                {
                    if (tok.CurrentKind == LuaTokenKind.String && !string.IsNullOrWhiteSpace(tok.CurrentText))
                    {
                        guilds[guildId] = tok.CurrentText;
                    }
                    else
                    {
                        tok.SkipValue();
                    }
                }
                else
                {
                    tok.SkipValue();
                }
            }
            tok.NextToken();
        }
    }

    private static void ReadFlatStringFields(LuaSavedVarsTokenizer tok, Dictionary<string, string> fields)
    {
        fields.Clear();
        // tok is at '{'
        tok.NextToken();
        while (tok.CurrentKind != LuaTokenKind.Eof && tok.CurrentKind != LuaTokenKind.RightBrace)
        {
            if (tok.CurrentKind == LuaTokenKind.Comma)
            {
                tok.NextToken();
                continue;
            }
            if ((tok.CurrentKind == LuaTokenKind.LeftBracket || tok.CurrentKind == LuaTokenKind.Identifier) &&
                tok.TryReadEntryKeyAndEquals(out var fKey, out _))
            {
                if (tok.CurrentKind == LuaTokenKind.String ||
                    tok.CurrentKind == LuaTokenKind.Number ||
                    tok.CurrentKind == LuaTokenKind.Identifier)
                {
                    fields[fKey] = tok.CurrentText;
                }
                else if (tok.CurrentKind == LuaTokenKind.LeftBrace)
                {
                    tok.SkipTableBody();
                }
            }
            tok.NextToken();
        }
    }

    private static void UpsertLatestKiosk(Dictionary<string, KioskObservation> byTrader, KioskObservation obs)
    {
        if (!byTrader.TryGetValue(obs.Trader, out var existing) || obs.Timestamp >= existing.Timestamp)
        {
            byTrader[obs.Trader] = obs;
        }
    }

    private static bool TryParseInt64Invariant(string text, out long value)
    {
        if (long.TryParse(text, NumberStyles.Integer, CultureInfo.InvariantCulture, out value))
            return true;
        if (double.TryParse(text, NumberStyles.Float, CultureInfo.InvariantCulture, out double d)
            && double.IsFinite(d)
            && d >= long.MinValue && d <= long.MaxValue
            && Math.Abs(d - Math.Truncate(d)) < 0.0001)
        {
            value = (long)Math.Truncate(d);
            return true;
        }
        value = 0;
        return false;
    }

    private static bool TryParseInt32Invariant(string text, out int value)
    {
        if (int.TryParse(text, NumberStyles.Integer, CultureInfo.InvariantCulture, out value))
            return true;
        if (TryParseInt64Invariant(text, out long l) && l >= int.MinValue && l <= int.MaxValue)
        {
            value = (int)l;
            return true;
        }
        value = 0;
        return false;
    }

    private static KioskObservation? MaterializeKiosk(string key, Dictionary<string, string> fields)
    {
        fields.TryGetValue("guildName", out var guildName);
        if (string.IsNullOrWhiteSpace(guildName)) return null;

        fields.TryGetValue("trader", out var trader);
        if (string.IsNullOrWhiteSpace(trader)) trader = key;

        fields.TryGetValue("zone", out var zone);
        fields.TryGetValue("city", out var city);
        fields.TryGetValue("x", out var x);
        fields.TryGetValue("y", out var y);
        fields.TryGetValue("observedBy", out var observedBy);
        fields.TryGetValue("source", out var source);

        int guildId = 0;
        if (fields.TryGetValue("guildId", out var gIdStr)) TryParseInt32Invariant(gIdStr, out guildId);

        long timestamp = 0;
        if (fields.TryGetValue("timestamp", out var tsStr)) TryParseInt64Invariant(tsStr, out timestamp);

        long? firstVacantAt = null;
        if (fields.TryGetValue("firstVacantAt", out var fvStr) && TryParseInt64Invariant(fvStr, out var fvVal) && fvVal > 0)
        {
            firstVacantAt = fvVal;
        }

        return new KioskObservation
        {
            Trader = trader,
            GuildId = guildId,
            GuildName = guildName,
            Zone = zone ?? "",
            City = city ?? "",
            X = x ?? "0",
            Y = y ?? "0",
            Timestamp = timestamp,
            ObservedBy = observedBy ?? "",
            Source = source ?? "",
            FirstVacantAt = firstVacantAt,
        };
    }

    private static PostFlipVacancyRecord? MaterializePostFlipVacancy(string key, Dictionary<string, string> fields)
    {
        fields.TryGetValue("trader", out var trader);
        if (string.IsNullOrWhiteSpace(trader))
        {
            int pipeIdx = key.IndexOf('|');
            trader = pipeIdx >= 0 ? key.Substring(pipeIdx + 1) : key;
        }
        if (string.IsNullOrWhiteSpace(trader)) return null;

        long firstVacantAt = 0;
        if (fields.TryGetValue("firstVacantAt", out var fvStr)) TryParseInt64Invariant(fvStr, out firstVacantAt);
        if (firstVacantAt <= 0) return null;

        long weekStart = 0;
        if (fields.TryGetValue("weekStart", out var wsStr)) TryParseInt64Invariant(wsStr, out weekStart);

        long lastVacantAt = firstVacantAt;
        if (fields.TryGetValue("lastVacantAt", out var lvStr) && TryParseInt64Invariant(lvStr, out var lvParsed) && lvParsed > firstVacantAt)
            lastVacantAt = lvParsed;

        int priorGuildId = 0;
        if (fields.TryGetValue("priorGuildId", out var pgIdStr)) TryParseInt32Invariant(pgIdStr, out priorGuildId);

        long claimedAt = 0;
        if (fields.TryGetValue("claimedAt", out var caStr)) TryParseInt64Invariant(caStr, out claimedAt);

        int claimedByGuildId = 0;
        if (fields.TryGetValue("claimedByGuildId", out var cgIdStr)) TryParseInt32Invariant(cgIdStr, out claimedByGuildId);

        fields.TryGetValue("city", out var city);
        fields.TryGetValue("zone", out var zone);
        fields.TryGetValue("status", out var status);
        fields.TryGetValue("vacantObservedBy", out var vacantObservedBy);
        fields.TryGetValue("vacantSource", out var vacantSource);
        fields.TryGetValue("priorGuildName", out var priorGuildName);
        fields.TryGetValue("claimedByGuildName", out var claimedByGuildName);
        fields.TryGetValue("claimedObservedBy", out var claimedObservedBy);
        fields.TryGetValue("claimSource", out var claimSource);
        fields.TryGetValue("displacedFromTrader", out var displacedFromTrader);
        fields.TryGetValue("displacedFromCity", out var displacedFromCity);

        return new PostFlipVacancyRecord
        {
            WeekStart = weekStart,
            Trader = trader,
            City = city ?? "",
            Zone = zone ?? "",
            Status = string.IsNullOrWhiteSpace(status) ? "vacant" : status,
            FirstVacantAt = firstVacantAt,
            LastVacantAt = lastVacantAt,
            VacantObservedBy = vacantObservedBy ?? "",
            VacantSource = vacantSource ?? "",
            PriorGuildName = priorGuildName ?? "",
            PriorGuildId = priorGuildId,
            ClaimedAt = claimedAt,
            ClaimedByGuildId = claimedByGuildId,
            ClaimedByGuildName = claimedByGuildName ?? "",
            ClaimedObservedBy = claimedObservedBy ?? "",
            ClaimSource = claimSource ?? "",
            DisplacedFromTrader = displacedFromTrader ?? "",
            DisplacedFromCity = displacedFromCity ?? "",
        };
    }
}
