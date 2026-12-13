// blaiseupdater.model.pas — configuration, status models, and pure helpers
// Copyright (c) 2026 Dio Affriza — SPDX-License-Identifier: MPL-2.0

unit BlaiseUpdater.Model;

interface

uses
  Classes, SysUtils, StrUtils, Generics.Collections, IO.Files, Streams,
  Json.Types, Json.Reader, Floria.Toolkit.Types;

type
  TUpdaterPhase = (
    upIdle,
    upChecking,
    upSyncRepo,
    upDownloadSeed,
    upDirectTry,
    upRollingBootstrap,
    upStageCompiler,
    upFixpointCheck,
    upInstallSymlinks,
    upCompleted,
    upFailed,
    upAborted
  );

  TUpdaterConfig = record
    WorkspaceDir         : string;
    RepoUrl              : string;
    Branch               : string;
    TargetRef            : string;
    SeedReleaseTag       : string;
    BinInstallDir        : string;
    LastBuiltSha         : string;
    FastDirectFirst      : Boolean;
    VerifyFixpoint       : Boolean;
    InstallSymlinks      : Boolean;
    PasbuildBuildCompiler: Boolean;
    DryRun               : Boolean;
  end;

  TRemoteReleaseInfo = record
    Valid       : Boolean;
    TagName     : string;
    TarballUrl  : string;
    PublishedAt : string;
    ErrorMessage: string;
  end;

  TLocalBlaiseStatus = record
    WorkspaceExists      : Boolean;
    IsGitRepo            : Boolean;
    CurrentBranch        : string;
    LocalCommitShort     : string;
    LocalCommitFull      : string;
    LocalCommitSubject   : string;
    LocalDescribeTag     : string;
    LatestLocalReleaseTag: string;
    LatestPreTag         : string;
    ActiveBinaryPath     : string;
    ActiveBinaryVersion  : string;
    CompilerTargetBinary : string;
    AvailableSeedTags    : string;
    RemoteLatestTag      : string;
    RemoteTarballUrl     : string;
    RemoteHeadShort      : string;
    RemoteHeadFull       : string;
    BehindCount          : Int32;
    UpdateAvailable      : Boolean;
    PasbuildPath         : string;
    ErrorMessage         : string;
  end;

function DefaultConfigIniPath(): string;
function DefaultUpdaterConfig(): TUpdaterConfig;
procedure ClearLocalBlaiseStatus(out AStatus: TLocalBlaiseStatus);
function LoadUpdaterConfig(const AIniPath: string = ''): TUpdaterConfig;
procedure SaveUpdaterConfig(const AConfig: TUpdaterConfig; const AIniPath: string = '');
function ValidateUpdaterConfig(const AConfig: TUpdaterConfig; out AError: string): Boolean;

function DetectHostPlatformSuffix(): string;
function ExpectedReleaseTarballName(const ATag, AArchSuffix: string): string;
function ComputePreReleaseDirName(const ACompilerVersion: string): string;
function ParseGitHubReleaseJson(const AJson, AArchSuffix: string): TRemoteReleaseInfo;
function ParseGitLsRemoteSha(const AOutput, ABranch: string): string;
function ParseBootstrapProgressLine(const ALine: string; out AStepIdx, AStepTotal: Int32; out AStepDesc: string): Boolean;
function ParseRollingInstalledLine(const ALine: string; out ABinPath, AVersion: string): Boolean;
function BuildSelfContainedCfgContent(): string;
function PhaseToLabel(APhase: TUpdaterPhase): string;
function ExpandHomePath(const APath: string): string;
function CompareFilesByteIdentical(const APathA, APathB: string; out AByteSize: Int64): Boolean;
function DeleteDirectoryRecursive(const ADir: string): Boolean;

implementation

procedure ClearLocalBlaiseStatus(out AStatus: TLocalBlaiseStatus);
begin
  AStatus.WorkspaceExists := False;
  AStatus.IsGitRepo := False;
  AStatus.CurrentBranch := '';
  AStatus.LocalCommitShort := '';
  AStatus.LocalCommitFull := '';
  AStatus.LocalCommitSubject := '';
  AStatus.LocalDescribeTag := '';
  AStatus.LatestLocalReleaseTag := '';
  AStatus.LatestPreTag := '';
  AStatus.ActiveBinaryPath := '';
  AStatus.ActiveBinaryVersion := '';
  AStatus.CompilerTargetBinary := '';
  AStatus.AvailableSeedTags := '';
  AStatus.RemoteLatestTag := '';
  AStatus.RemoteTarballUrl := '';
  AStatus.RemoteHeadShort := '';
  AStatus.RemoteHeadFull := '';
  AStatus.BehindCount := -1;
  AStatus.UpdateAvailable := False;
  AStatus.PasbuildPath := '';
  AStatus.ErrorMessage := '';
end;

function ExpandHomePath(const APath: string): string;
var
  homeDir: string;
begin
  Result := Trim(APath);
  if Result = '' then Exit('');
  if (Result = '~') or ((Length(Result) >= 2) and (Copy(Result, 0, 2) = '~/')) then
  begin
    homeDir := ExcludeTrailingPathDelimiter(GetEnvironmentVariable('HOME'));
    if homeDir <> '' then
    begin
      if Result = '~' then
        Result := homeDir
      else
        Result := homeDir + Copy(Result, 1, Length(Result) - 1);
    end;
  end;
end;

function DefaultConfigIniPath(): string;
var
  cfgHome: string;
begin
  cfgHome := GetEnvironmentVariable('XDG_CONFIG_HOME');
  if cfgHome = '' then
    cfgHome := IncludeTrailingPathDelimiter(GetEnvironmentVariable('HOME')) + '.config';
  Result := IncludeTrailingPathDelimiter(cfgHome) + 'kirana/blaise-updater.ini';
end;

function DefaultUpdaterConfig(): TUpdaterConfig;
var
  homeDir: string;
begin
  homeDir := IncludeTrailingPathDelimiter(GetEnvironmentVariable('HOME'));
  Result.WorkspaceDir := homeDir + 'blaise/files';
  Result.RepoUrl := 'https://github.com/graemeg/blaise.git';
  Result.Branch := 'master';
  Result.TargetRef := 'HEAD';
  Result.SeedReleaseTag := 'auto';
  Result.BinInstallDir := homeDir + '.local/bin';
  Result.LastBuiltSha := '';
  Result.FastDirectFirst := True;
  Result.VerifyFixpoint := True;
  Result.InstallSymlinks := True;
  Result.PasbuildBuildCompiler := True;
  Result.DryRun := False;
end;

function ParseIniBool(const AVal: string; ADefault: Boolean): Boolean;
var
  s: string;
begin
  s := LowerCase(Trim(AVal));
  if (s = '1') or (s = 'true') or (s = 'yes') or (s = 'on') then
    Result := True
  else if (s = '0') or (s = 'false') or (s = 'no') or (s = 'off') then
    Result := False
  else
    Result := ADefault;
end;

function LoadUpdaterConfig(const AIniPath: string): TUpdaterConfig;
var
  path, content, line, section, key, val: string;
  lines: TList<string>;
  i, eqPos: Int32;
begin
  Result := DefaultUpdaterConfig();
  path := AIniPath;
  if path = '' then
    path := DefaultConfigIniPath();
  if not FileExists(path) then Exit;

  try
    content := FtReadTextFile(path);
  except
    Exit;
  end;

  section := '';
  lines := SplitLines(content);
  for i := 0 to lines.Count - 1 do
  begin
    line := Trim(lines[i]);
    if (line = '') or (line[0] = Ord(';')) or (line[0] = Ord('#')) then
      Continue;

    if (line[0] = Ord('[')) and (line[Length(line) - 1] = Ord(']')) then
    begin
      section := LowerCase(Trim(Copy(line, 1, Length(line) - 2)));
      Continue;
    end;

    eqPos := Pos('=', line);
    if eqPos <= 0 then
      Continue;

    key := LowerCase(Trim(Copy(line, 0, eqPos)));
    val := Trim(Copy(line, eqPos + 1, Length(line) - eqPos - 1));

    if section = 'paths' then
    begin
      if key = 'workspacedir' then
        Result.WorkspaceDir := ExpandHomePath(val)
      else if key = 'bininstalldir' then
        Result.BinInstallDir := ExpandHomePath(val);
    end
    else if section = 'source' then
    begin
      if key = 'repourl' then
        Result.RepoUrl := val
      else if key = 'branch' then
        Result.Branch := val
      else if key = 'targetref' then
        Result.TargetRef := val
      else if key = 'seedreleasetag' then
        Result.SeedReleaseTag := val;
    end
    else if section = 'state' then
    begin
      if key = 'lastbuiltsha' then
        Result.LastBuiltSha := val;
    end
    else if section = 'options' then
    begin
      if key = 'fastdirectfirst' then
        Result.FastDirectFirst := ParseIniBool(val, Result.FastDirectFirst)
      else if key = 'verifyfixpoint' then
        Result.VerifyFixpoint := ParseIniBool(val, Result.VerifyFixpoint)
      else if key = 'installsymlinks' then
        Result.InstallSymlinks := ParseIniBool(val, Result.InstallSymlinks)
      else if key = 'pasbuildbuildcompiler' then
        Result.PasbuildBuildCompiler := ParseIniBool(val, Result.PasbuildBuildCompiler);
    end;
  end;
end;

function FormatIniBool(AVal: Boolean): string;
begin
  if AVal then
    Result := '1'
  else
    Result := '0';
end;

procedure SaveUpdaterConfig(const AConfig: TUpdaterConfig; const AIniPath: string);
var
  path, dirPath: string;
  sb: TStringBuilder;
begin
  path := AIniPath;
  if path = '' then
    path := DefaultConfigIniPath();
  dirPath := ExtractFileDir(path);
  if (dirPath <> '') and (not DirectoryExists(dirPath)) then
    ForceDirectories(dirPath);

  sb := TStringBuilder.Create();
  sb.Append('[Paths]' + LineEnding);
  sb.Append('WorkspaceDir=' + AConfig.WorkspaceDir + LineEnding);
  sb.Append('BinInstallDir=' + AConfig.BinInstallDir + LineEnding);
  sb.Append(LineEnding + '[Source]' + LineEnding);
  sb.Append('RepoUrl=' + AConfig.RepoUrl + LineEnding);
  sb.Append('Branch=' + AConfig.Branch + LineEnding);
  sb.Append('TargetRef=' + AConfig.TargetRef + LineEnding);
  sb.Append('SeedReleaseTag=' + AConfig.SeedReleaseTag + LineEnding);
  sb.Append(LineEnding + '[State]' + LineEnding);
  sb.Append('LastBuiltSha=' + AConfig.LastBuiltSha + LineEnding);
  sb.Append(LineEnding + '[Options]' + LineEnding);
  sb.Append('FastDirectFirst=' + FormatIniBool(AConfig.FastDirectFirst) + LineEnding);
  sb.Append('VerifyFixpoint=' + FormatIniBool(AConfig.VerifyFixpoint) + LineEnding);
  sb.Append('InstallSymlinks=' + FormatIniBool(AConfig.InstallSymlinks) + LineEnding);
  sb.Append('PasbuildBuildCompiler=' + FormatIniBool(AConfig.PasbuildBuildCompiler) + LineEnding);

  FtWriteTextFile(path, sb.ToString());
end;

function ValidateUpdaterConfig(const AConfig: TUpdaterConfig; out AError: string): Boolean;
begin
  AError := '';
  if Trim(AConfig.WorkspaceDir) = '' then
  begin
    AError := 'Workspace directory is required.';
    Exit(False);
  end;
  if Trim(AConfig.RepoUrl) = '' then
  begin
    AError := 'Git repository URL is required.';
    Exit(False);
  end;
  if Trim(AConfig.Branch) = '' then
  begin
    AError := 'Target git branch is required.';
    Exit(False);
  end;
  if AConfig.InstallSymlinks and (Trim(AConfig.BinInstallDir) = '') then
  begin
    AError := 'Binary install directory is required when symlinking is enabled.';
    Exit(False);
  end;
  Result := True;
end;

function DetectHostPlatformSuffix(): string;
begin
  {$IFDEF CPUAARCH64}
  Result := 'linux-arm64';
  {$ELSE}
  Result := 'linux-x86_64';
  {$ENDIF}
end;

function ExpectedReleaseTarballName(const ATag, AArchSuffix: string): string;
begin
  Result := 'blaise-' + ATag + '-' + AArchSuffix + '.tar.gz';
end;

function ComputePreReleaseDirName(const ACompilerVersion: string): string;
const
  SnapshotSuffix = '-SNAPSHOT';
  PreSuffix = '-pre';
var
  baseVer: string;
begin
  baseVer := Trim(ACompilerVersion);
  if baseVer = '' then Exit('v0.0.0-pre');
  if (Length(baseVer) > Length(SnapshotSuffix)) and
     SameText(Copy(baseVer, Length(baseVer) - Length(SnapshotSuffix), Length(SnapshotSuffix)), SnapshotSuffix) then
    Delete(baseVer, Length(baseVer) - Length(SnapshotSuffix), Length(SnapshotSuffix));
  if (Length(baseVer) > 0) and (baseVer[0] <> Ord('v')) and (baseVer[0] <> Ord('V')) then
    baseVer := 'v' + baseVer;
  if (Length(baseVer) <= Length(PreSuffix)) or
     (not SameText(Copy(baseVer, Length(baseVer) - Length(PreSuffix), Length(PreSuffix)), PreSuffix)) then
    baseVer := baseVer + PreSuffix;
  Result := baseVer;
end;

function JsonGetStringDef(AObj: TJSONObject; const AKey, ADefault: string): string;
var
  d: TJSONData;
begin
  if AObj = nil then Exit(ADefault);
  d := AObj.Find(AKey);
  if (d <> nil) and (not d.IsNull()) then
    Result := d.AsString
  else
    Result := ADefault;
end;

function ParseGitHubReleaseJson(const AJson, AArchSuffix: string): TRemoteReleaseInfo;
var
  rootData, d: TJSONData;
  rootObj, assetObj: TJSONObject;
  assetsArr: TJSONArray;
  expectedName, assetName, dlUrl, msg: string;
  i: Int32;
begin
  Result.Valid := False;
  Result.TagName := '';
  Result.TarballUrl := '';
  Result.PublishedAt := '';
  Result.ErrorMessage := '';

  if Trim(AJson) = '' then
  begin
    Result.ErrorMessage := 'Empty response from GitHub Releases API.';
    Exit;
  end;

  rootData := nil;
  try
    try
      rootData := GetJSON(AJson);
    except
      on E: Exception do
      begin
        Result.ErrorMessage := 'Invalid GitHub API JSON: ' + E.Message;
        Exit;
      end;
    end;

    if not (rootData is TJSONObject) then
    begin
      Result.ErrorMessage := 'Unexpected GitHub Releases response format.';
      Exit;
    end;

    rootObj := TJSONObject(rootData);
    msg := JsonGetStringDef(rootObj, 'message', '');
    Result.TagName := JsonGetStringDef(rootObj, 'tag_name', '');
    if Result.TagName = '' then
    begin
      if msg <> '' then
        Result.ErrorMessage := 'GitHub API: ' + msg
      else
        Result.ErrorMessage := 'Release tag_name not found in response.';
      Exit;
    end;

    Result.PublishedAt := JsonGetStringDef(rootObj, 'published_at', '');
    expectedName := ExpectedReleaseTarballName(Result.TagName, AArchSuffix);

    d := rootObj.Find('assets');
    if (d <> nil) and (d is TJSONArray) then
      assetsArr := TJSONArray(d)
    else
      assetsArr := nil;

    if assetsArr <> nil then
    begin
      for i := 0 to assetsArr.Count - 1 do
      begin
        if not (assetsArr.Items[i] is TJSONObject) then Continue;
        assetObj := TJSONObject(assetsArr.Items[i]);
        assetName := JsonGetStringDef(assetObj, 'name', '');
        dlUrl := JsonGetStringDef(assetObj, 'browser_download_url', '');
        if SameText(assetName, expectedName) and (dlUrl <> '') then
        begin
          Result.TarballUrl := dlUrl;
          Break;
        end;
        if (Result.TarballUrl = '') and
           (Pos(AArchSuffix, assetName) >= 0) and
           (Pos('.tar.gz', assetName) >= 0) and
           (dlUrl <> '') then
          Result.TarballUrl := dlUrl;
      end;
    end;

    if Result.TarballUrl = '' then
      Result.TarballUrl := 'https://github.com/graemeg/blaise/releases/download/' +
        Result.TagName + '/' + expectedName;

    Result.Valid := True;
  finally
    rootData := nil;
  end;
end;

function ParseGitLsRemoteSha(const AOutput, ABranch: string): string;
var
  lines: TList<string>;
  i, tabPos: Int32;
  line, shaPart, refPart, wantRef: string;
begin
  Result := '';
  if Trim(AOutput) = '' then Exit;
  wantRef := 'refs/heads/' + Trim(ABranch);

  lines := SplitLines(AOutput);
  for i := 0 to lines.Count - 1 do
  begin
    line := Trim(lines[i]);
    if line = '' then Continue;
    tabPos := Pos(#9, line);
    if tabPos < 0 then
      tabPos := Pos(' ', line);
    if tabPos <= 0 then Continue;

    shaPart := Trim(Copy(line, 0, tabPos));
    refPart := Trim(Copy(line, tabPos + 1, Length(line) - tabPos - 1));
    if (refPart = wantRef) or ((ABranch = '') and (refPart = 'HEAD')) then
      Exit(shaPart);
  end;
  if lines.Count > 0 then
  begin
    line := Trim(lines[0]);
    tabPos := Pos(#9, line);
    if tabPos > 0 then
      Result := Trim(Copy(line, 0, tabPos));
  end;
end;

function ParseBootstrapProgressLine(const ALine: string; out AStepIdx, AStepTotal: Int32; out AStepDesc: string): Boolean;
var
  s, inner: string;
  closeBrk, slashPos: Int32;
begin
  Result := False;
  AStepIdx := 0;
  AStepTotal := 0;
  AStepDesc := '';

  s := TrimLeft(ALine);
  if (s = '') or (s[0] <> Ord('[')) then Exit;
  closeBrk := Pos(']', s);
  if closeBrk < 4 then Exit;

  inner := Copy(s, 1, closeBrk - 1);
  slashPos := Pos('/', inner);
  if slashPos <= 0 then Exit;

  if not TryStrToInt(Copy(inner, 0, slashPos), AStepIdx) then Exit;
  if not TryStrToInt(Copy(inner, slashPos + 1, Length(inner) - slashPos - 1), AStepTotal) then Exit;
  if (AStepIdx <= 0) or (AStepTotal <= 0) then Exit;

  AStepDesc := Trim(Copy(s, closeBrk + 1, Length(s) - closeBrk - 1));
  Result := True;
end;

function ParseRollingInstalledLine(const ALine: string; out ABinPath, AVersion: string): Boolean;
const
  Prefix = 'Installed: ';
var
  s, rest: string;
  pVer, pEnd: Int32;
begin
  Result := False;
  ABinPath := '';
  AVersion := '';

  s := Trim(ALine);
  if (Length(s) < Length(Prefix)) or (Copy(s, 0, Length(Prefix)) <> Prefix) then Exit;
  rest := Trim(Copy(s, Length(Prefix), Length(s) - Length(Prefix)));

  pVer := Pos('[version ', rest);
  if pVer >= 0 then
  begin
    ABinPath := Trim(Copy(rest, 0, pVer));
    rest := Copy(rest, pVer + 9, Length(rest) - pVer - 9);
    pEnd := Pos(']', rest);
    if pEnd >= 0 then
      AVersion := Trim(Copy(rest, 0, pEnd));
  end
  else
    ABinPath := Trim(rest);

  Result := ABinPath <> '';
end;

function BuildSelfContainedCfgContent(): string;
begin
  Result :=
    '# Generated by blaise-updater so this -pre binary resolves RTL and stdlib' + LineEnding +
    '# relative to its directory under releases/v*-pre/.' + LineEnding +
    'rtl-src=../../compiler/src/main/pascal' + LineEnding +
    'unit-path=../../stdlib/src/main/pascal' + LineEnding;
end;

function PhaseToLabel(APhase: TUpdaterPhase): string;
begin
  case APhase of
    upIdle:             Result := 'Idle';
    upChecking:         Result := 'Checking local installation and GitHub remote...';
    upSyncRepo:         Result := 'Synchronizing Git repository...';
    upDownloadSeed:     Result := 'Ensuring release bootstrap binary...';
    upDirectTry:        Result := 'Attempting 1-step direct compiler build...';
    upRollingBootstrap: Result := 'Running pure-Pascal rolling bootstrap chain...';
    upStageCompiler:    Result := 'Building compiler target binary...';
    upFixpointCheck:    Result := 'Verifying self-hosting binary fixpoint (stage-2 == stage-3)...';
    upInstallSymlinks:  Result := 'Configuring blaise.cfg and installing binary links...';
    upCompleted:        Result := 'Blaise compiler updated and verified.';
    upFailed:           Result := 'Update failed. Review log details below.';
    upAborted:          Result := 'Update aborted by user.';
  else
    Result := 'Idle';
  end;
end;

function CompareFilesByteIdentical(const APathA, APathB: string; out AByteSize: Int64): Boolean;
const
  ChunkSize = 65536;
var
  fsA, fsB: TFileInputStream;
  bufA, bufB: array[0..ChunkSize - 1] of Byte;
  readA, readB, i: Int32;
  totalRead, sizeA, sizeB: Int64;
begin
  Result := False;
  AByteSize := 0;
  if (not FileExists(APathA)) or (not FileExists(APathB)) then Exit(False);

  fsA := TFileInputStream.Create(APathA);
  try
    fsB := TFileInputStream.Create(APathB);
    try
      sizeA := fsA.Size();
      sizeB := fsB.Size();
      if sizeA <> sizeB then Exit(False);
      AByteSize := sizeA;
      totalRead := 0;
      while totalRead < sizeA do
      begin
        readA := fsA.Read(@bufA[0], ChunkSize);
        readB := fsB.Read(@bufB[0], ChunkSize);
        if readA <> readB then Exit(False);
        if readA <= 0 then Break;
        for i := 0 to readA - 1 do
          if bufA[i] <> bufB[i] then
            Exit(False);
        totalRead := totalRead + readA;
      end;
      Result := totalRead = sizeA;
    finally
      fsB.Close();
      fsB := nil;
    end;
  finally
    fsA.Close();
    fsA := nil;
  end;
end;

function DeleteDirectoryRecursive(const ADir: string): Boolean;
var
  cleanDir: string;
begin
  Result := True;
  cleanDir := ExcludeTrailingPathDelimiter(ADir);
  if (cleanDir = '') or (not DirectoryExists(cleanDir)) then Exit(True);
  try
    DeleteTree(cleanDir);
  except
    Result := False;
  end;
end;

end.
