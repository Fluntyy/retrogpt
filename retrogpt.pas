program RetroGPT;

{$APPTYPE CONSOLE}
{$H+}
{$R retrogpt.res}

uses
  Windows, SysUtils, StrUtils, WinInet;

procedure LogDebug(const S: string);
var
  h: THandle;
  data: UTF8String;
  written: DWORD;
begin
  data := UTF8Encode(S + sLineBreak);
  h := CreateFileA(PAnsiChar(AnsiString('debug.log')),
    GENERIC_WRITE,
    FILE_SHARE_READ,
    nil,
    OPEN_ALWAYS,
    FILE_ATTRIBUTE_NORMAL,
    0);
  if h <> INVALID_HANDLE_VALUE then
  begin
    SetFilePointer(h, 0, nil, FILE_END);
    if Length(data) > 0 then
      WriteFile(h, PAnsiChar(data)^, Length(data), written, nil);
    CloseHandle(h);
  end;
end;

function HttpPost(const URL, Payload: string): string;
var
  hInet, hConn, hReq: HINTERNET;
  Buffer: array[0..4095] of Byte;
  BytesRead: Cardinal;
  OutStr: string;
  Host, Path: string;
  p: Integer;
  LocalURL: string;
  Port: Word;
  Flags: DWORD;
  PayloadAnsi: UTF8String;
  ResponsePart: UTF8String;
  HeadersAnsi: AnsiString;
  TryURL: string;
  Attempt: Integer;
  IsSecure: Boolean;
begin
  OutStr := '';
  for Attempt := 0 to 1 do
  begin
    if Attempt = 0 then
      TryURL := URL
    else
    begin
      if Pos('https://', LowerCase(URL)) = 1 then
        TryURL := 'http://' + Copy(URL, Length('https://') + 1, MaxInt)
      else
        TryURL := URL;
    end;

      LocalURL := TryURL;
      p := Pos('://', LocalURL);
      if p > 0 then
        Delete(LocalURL, 1, p + 2);

      p := Pos('/', LocalURL);
      if p > 0 then
      begin
        Host := Copy(LocalURL, 1, p - 1);
        Path := Copy(LocalURL, p, Length(LocalURL));
      end
      else
      begin
        Host := LocalURL;
        Path := '/';
      end;

      IsSecure := Pos('https://', LowerCase(TryURL)) = 1;
      if IsSecure then
        Port := 443
      else
        Port := 80;

      Flags := INTERNET_FLAG_RELOAD;
      if IsSecure then
        Flags := Flags or INTERNET_FLAG_SECURE;

      hInet := InternetOpenA('RetroGPT', INTERNET_OPEN_TYPE_DIRECT, nil, nil, 0);
      if hInet = nil then
        Continue;

      hConn := InternetConnectA(hInet, PAnsiChar(AnsiString(Host)), Port,
        nil, nil, INTERNET_SERVICE_HTTP, 0, 0);
      if hConn = nil then
      begin
        InternetCloseHandle(hInet);
        Continue;
      end;

      hReq := HttpOpenRequestA(
        hConn,
        'POST',
        PAnsiChar(AnsiString(Path)),
        nil,
        nil,
        nil,
        Flags,
        0
      );

      if hReq = nil then
      begin
        InternetCloseHandle(hConn);
        InternetCloseHandle(hInet);
        Continue;
      end;

      PayloadAnsi := UTF8Encode(Payload);
      HeadersAnsi := 'Host: ' + Host + #13#10 +
             'Content-Type: application/json' + #13#10 +
             'Accept: application/json' + #13#10 +
             'Content-Length: ' + IntToStr(Length(PayloadAnsi)) + #13#10;
        { LogDebug function removed to reduce binary size }
      if not HttpSendRequestA(
        hReq,
        PAnsiChar(HeadersAnsi),
        Length(HeadersAnsi),
        PAnsiChar(PayloadAnsi),
        Length(PayloadAnsi)
        ) then
      begin
        InternetCloseHandle(hReq);
        InternetCloseHandle(hConn);
        InternetCloseHandle(hInet);
        Continue;
      end;

      OutStr := '';
      repeat
        if not InternetReadFile(hReq, @Buffer, SizeOf(Buffer), BytesRead) then
          Break;
        if BytesRead = 0 then
          Break;
        SetString(ResponsePart, PAnsiChar(@Buffer[0]), BytesRead);
        OutStr := OutStr + UTF8Decode(ResponsePart);
      until False;

      InternetCloseHandle(hReq);
      InternetCloseHandle(hConn);
      InternetCloseHandle(hInet);

      if OutStr <> '' then
      begin
        HttpPost := OutStr;
        Exit;
      end;
    end;

  HttpPost := '';
end;

procedure ClearConsole;
var
  hStdOut: THandle;
  coordScreen: TCoord;
  csbi: TConsoleScreenBufferInfo;
  dwConSize: DWORD;
  dwCharsWritten: DWORD;
begin
  hStdOut := GetStdHandle(STD_OUTPUT_HANDLE);
  if hStdOut = INVALID_HANDLE_VALUE then Exit;

  if not GetConsoleScreenBufferInfo(hStdOut, csbi) then Exit;

  dwConSize := csbi.dwSize.X * csbi.dwSize.Y;
  coordScreen.X := 0;
  coordScreen.Y := 0;

  FillConsoleOutputCharacter(hStdOut, ' ', dwConSize, coordScreen, dwCharsWritten);
  GetConsoleScreenBufferInfo(hStdOut, csbi);
  FillConsoleOutputAttribute(hStdOut, csbi.wAttributes, dwConSize, coordScreen, dwCharsWritten);
  SetConsoleCursorPosition(hStdOut, coordScreen);

  WriteLn('RetroGPT, console-based AI client. Powered by ch.at. Type /help for commands.');
  WriteLn;
end;

function ExtractAssistantMessage(const JSON: string): string;
var
  key: string;
  pos0, pos1, i, L: Integer;
  contentStart, contentEnd: Integer;
  temp, outStr: string;
  bsCount, j: Integer;
  hex: string;
  codePoint: Integer;
  c: Char;
  v: Integer;
  validHex: Boolean;
begin
  key := '"content":';
  pos0 := PosEx(key, JSON, 1);
  if pos0 = 0 then
  begin
    ExtractAssistantMessage := '(no content)';
    Exit;
  end;

  while True do
  begin
    pos1 := PosEx(key, JSON, pos0 + 1);
    if pos1 = 0 then
      Break;
    pos0 := pos1;
  end;

  i := pos0 + Length(key);
  L := Length(JSON);
  while (i <= L) and (JSON[i] <> '"') do Inc(i);
  if i > L then
  begin
    ExtractAssistantMessage := '(bad content parse)';
    Exit;
  end;
  contentStart := i + 1;

  i := contentStart;
  contentEnd := 0;
  while i <= L do
  begin
    if JSON[i] = '"' then
    begin
      { count backslashes immediately before this quote }
      bsCount := 0;
      j := i - 1;
      while (j >= contentStart) and (JSON[j] = '\') do
      begin
        Inc(bsCount);
        Dec(j);
      end;
      if (bsCount mod 2) = 0 then
      begin
        contentEnd := i - 1;
        Break;
      end;
    end;
    Inc(i);
  end;

  if contentEnd = 0 then
  begin
    ExtractAssistantMessage := '(bad content parse)';
    Exit;
  end;

  temp := Copy(JSON, contentStart, contentEnd - contentStart + 1);

  { another unescape thing for json }
  outStr := '';
  i := 1;
  L := Length(temp);
  while i <= L do
  begin
    if (temp[i] = '\') and (i < L) then
    begin
      case temp[i+1] of
        '"': outStr := outStr + '"';
        '\': outStr := outStr + '\';
        '/': outStr := outStr + '/';
        'n': outStr := outStr + #10;
        'r': outStr := outStr + #13;
        't': outStr := outStr + #9;
        'b': outStr := outStr + #8;
        'f': outStr := outStr + #12;
        'u': begin
               if i + 5 <= L then
               begin
                 hex := Copy(temp, i + 2, 4);
                 { parse hex manually }
                 codePoint := 0;
                 validHex := True;
                 for j := 1 to 4 do
                 begin
                   c := hex[j];
                   if c in ['0'..'9'] then
                     v := Ord(c) - Ord('0')
                   else if c in ['A'..'F'] then
                     v := Ord(c) - Ord('A') + 10
                   else if c in ['a'..'f'] then
                     v := Ord(c) - Ord('a') + 10
                   else
                   begin
                     validHex := False;
                     Break;
                   end;
                   codePoint := (codePoint shl 4) + v;
                 end;
                   if validHex then
                   begin
                     { convert codePoint to Unicode (UTF-16) characters }
                     if codePoint <= $FFFF then
                     begin
                       outStr := outStr + WideChar(codePoint);
                     end
                     else if codePoint <= $10FFFF then
                     begin
                       Dec(codePoint, $10000);
                       outStr := outStr + WideChar($D800 + (codePoint shr 10)) + WideChar($DC00 + (codePoint and $3FF));
                     end;
                     Inc(i, 6);
                     Continue;
                   end;
               end;
             end;
      else
        outStr := outStr + temp[i+1];
      end;
      Inc(i, 2);
    end
    else
    begin
      outStr := outStr + temp[i];
      Inc(i);
    end;
  end;

  ExtractAssistantMessage := outStr;
end;

function JsonEscape(const S: string): string;
begin
  JsonEscape := S;
  { just make the formatting works }
  JsonEscape := StringReplace(JsonEscape, '\', '\\', [rfReplaceAll]);
  JsonEscape := StringReplace(JsonEscape, '"', '\"', [rfReplaceAll]);
  JsonEscape := StringReplace(JsonEscape, #13, '\r', [rfReplaceAll]);
  JsonEscape := StringReplace(JsonEscape, #10, '\n', [rfReplaceAll]);
  JsonEscape := StringReplace(JsonEscape, #9, '\t', [rfReplaceAll]);
  JsonEscape := StringReplace(JsonEscape, #8, '\b', [rfReplaceAll]);
  JsonEscape := StringReplace(JsonEscape, #12, '\f', [rfReplaceAll]);
end;

const
  ModelURL = 'http://ch.at/v1/chat/completions';

var
  UserInput: string;
  Payload: string;
  JSONResponse: string;
  Reply: string;
  Messages: string;
  DebugMode: Boolean;
  hOut: THandle;
  defaultAttr: Word;
  cyan, green, red: Word;

begin
  WriteLn('RetroGPT, console-based AI client. Powered by ch.at. Type /help for commands.');
  WriteLn;

  hOut := GetStdHandle(STD_OUTPUT_HANDLE);
  defaultAttr := FOREGROUND_RED or FOREGROUND_GREEN or FOREGROUND_BLUE;
  cyan := FOREGROUND_GREEN or FOREGROUND_BLUE or FOREGROUND_INTENSITY;
  green := FOREGROUND_GREEN or FOREGROUND_INTENSITY;
  red := FOREGROUND_RED or FOREGROUND_INTENSITY;

  Messages := '{"messages":[{"role":"developer","content":"You are a plain-text only assistant. No markdown. No formatting."}';
  DebugMode := False;

  while True do
  begin
    SetConsoleTextAttribute(hOut, cyan);
    Write('>> ');
    SetConsoleTextAttribute(hOut, defaultAttr);
    ReadLn(UserInput);

    case Trim(LowerCase(UserInput)) of
      '/exit':
        Break;
      '/help':
        begin
          SetConsoleTextAttribute(hOut, cyan);
          WriteLn('  /help   - Display this help message');
          WriteLn('  /clear  - Clear the chat history');
          WriteLn('  /exit   - Exit the application');
          WriteLn('  /debug  - Toggle debug mode (shows raw payloads and responses)');
          WriteLn;
          SetConsoleTextAttribute(hOut, defaultAttr);
          Continue;
        end;
      '/clear':
        begin
          ClearConsole;
          Messages := '{"messages":[{"role":"developer","content":"You are a plain-text only assistant. No markdown. No formatting."}';
          Continue;
        end;
      '/debug':
        begin
          DebugMode := not DebugMode;
          SetConsoleTextAttribute(hOut, cyan);
          if DebugMode then
            WriteLn('Debug mode: ON - raw payloads and responses will be shown')
          else
            WriteLn('Debug mode: OFF');
          SetConsoleTextAttribute(hOut, defaultAttr);
          WriteLn;
          Continue;
        end;
    end;

    { prevent commands from being sent to the ch.at cause i'm stupid and making a typo all the time}
    if TrimLeft(UserInput) <> '' then
    begin
      if TrimLeft(UserInput)[1] = '/' then
      begin
        SetConsoleTextAttribute(hOut, red);
        WriteLn('Invalid command. Type /help for a list of commands.');
        WriteLn;
        SetConsoleTextAttribute(hOut, defaultAttr);
        Continue;
      end;
    end;

    Messages := Messages + ',{"role":"user","content":"' + JsonEscape(UserInput) + '"}';

    Payload := Messages + ']}';

    if DebugMode then
    begin
      SetConsoleTextAttribute(hOut, cyan);
      WriteLn('[DEBUG] Outgoing payload:');
      SetConsoleTextAttribute(hOut, defaultAttr);
      WriteLn(Payload);
      LogDebug('[DEBUG] Outgoing payload:');
      LogDebug(Payload);
      WriteLn;
    end;

    JSONResponse := HttpPost(ModelURL, Payload);

    if DebugMode then
    begin
      SetConsoleTextAttribute(hOut, red);
      WriteLn('[DEBUG] Raw response:');
      SetConsoleTextAttribute(hOut, defaultAttr);
      WriteLn(JSONResponse);
      LogDebug('[DEBUG] Raw response:');
      LogDebug(JSONResponse);
      LogDebug('----');
      WriteLn;
    end;

    if JSONResponse = '' then
    begin
      SetConsoleTextAttribute(hOut, red);
      WriteLn('! No response from server or network error.');
      SetConsoleTextAttribute(hOut, defaultAttr);
      Continue;
    end;

    Reply := ExtractAssistantMessage(JSONResponse);

    SetConsoleTextAttribute(hOut, green);
    WriteLn(Reply);
    SetConsoleTextAttribute(hOut, defaultAttr);
    WriteLn;

    Messages := Messages + ',{"role":"assistant","content":"' + JsonEscape(Reply) + '"}';
  end;

end.
