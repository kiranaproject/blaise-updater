// blaiseupdater.model.pas — configuration, status models, and pure helpers
// Copyright (c) 2026 Dio Affriza — SPDX-License-Identifier: MPL-2.0

unit BlaiseUpdater.Model;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, IniFiles, fpjson, jsonparser;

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
    BehindCount          : Integer;
    UpdateAvailable      : Boolean;
    PasbuildPath         : string;
    ErrorMessage         : string;
  end;

function DefaultConfigIniPath(): string;
function DefaultUpdaterConfig(): TUpdaterConfig;
function LoadUpdaterConfig(const AIniPath: string = ''): TUpdaterConfig;
procedure SaveUpdaterConfig(const AConfig: TUpdaterConfig; const AIniPath: string = '');
function ValidateUpdaterConfig(const AConfig: TUpdaterConfig; out AError: string): Boolean;

function DetectHostPlatformSuffix(): string;
function ExpectedReleaseTarballName(const ATag, AArchSuffix: string): string;
function ComputePreReleaseDirName(const ACompilerVersion: string): string;
function ParseGitHubReleaseJson(const AJson, AArchSuffix: string): TRemoteReleaseInfo;
function ParseGitLsRemoteSha(const AOutput, ABranch: string): string;
function ParseBootstrapProgressLine(const ALine: string; out AStepIdx, AStepTotal: Integer; out AStepDesc: string): Boolean;
function ParseRollingInstalledLine(const ALine: string; out ABinPath, AVersion: string): Boolean;
function BuildSelfContainedCfgContent(): string;
function PhaseToLabel(APhase: TUpdaterPhase): string;
function ExpandHomePath(const APath: string): string;
function CompareFilesByteIdentical(const APathA, APathB: string; out AByteSize: Int64): Boolean;
function DeleteDirectoryRecursive(const ADir: string): Boolean;

implementation

function ExpandHomePath(const APath: string): string;
var
  homeDir: string;
begin
  Result := Trim(APath);
  if Result = '' then Exit('');
  if (Result = '~') or (Copy(Result, 1, 2) = '~/') then
  begin
    homeDir := ExcludeTrailingPathDelimiter(GetEnvironmentVariable('HOME'));
    if homeDir <> '' then
    begin
      if Result = '~' then
        Result := homeDir
      else
        Result := homeDir + Copy(Result, 2, Length(Result) - 1);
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

function LoadUpdaterConfig(const AIniPath: string): TUpdaterConfig;
var
  path: string;
  ini: TIniFile;
begin
  Result := DefaultUpdaterConfig();
  path := AIniPath;
  if path = '' then
    path := DefaultConfigIniPath();
  if not FileExists(path) then Exit;

  ini := TIniFile.Create(path);
  try
    Result.WorkspaceDir := ExpandHomePath(ini.ReadString('Paths', 'WorkspaceDir', Result.WorkspaceDir));
    Result.BinInstallDir := ExpandHomePath(ini.ReadString('Paths', 'BinInstallDir', Result.BinInstallDir));
    Result.RepoUrl := Trim(ini.ReadString('Source', 'RepoUrl', Result.RepoUrl));
    Result.Branch := Trim(ini.ReadString('Source', 'Branch', Result.Branch));
    Result.TargetRef := Trim(ini.ReadString('Source', 'TargetRef', Result.TargetRef));
    Result.SeedReleaseTag := Trim(ini.ReadString('Source', 'SeedReleaseTag', Result.SeedReleaseTag));
    Result.LastBuiltSha := Trim(ini.ReadString('State', 'LastBuiltSha', Result.LastBuiltSha));
    Result.FastDirectFirst := ini.ReadBool('Options', 'FastDirectFirst', Result.FastDirectFirst);
    Result.VerifyFixpoint := ini.ReadBool('Options', 'VerifyFixpoint', Result.VerifyFixpoint);
    Result.InstallSymlinks := ini.ReadBool('Options', 'InstallSymlinks', Result.InstallSymlinks);
    Result.PasbuildBuildCompiler := ini.ReadBool('Options', 'PasbuildBuildCompiler', Result.PasbuildBuildCompiler);
  finally
    ini.Free();
  end;
end;

procedure SaveUpdaterConfig(const AConfig: TUpdaterConfig; const AIniPath: string);
var
  path, dirPath: string;
  ini: TIniFile;
begin
  path := AIniPath;
  if path = '' then
    path := DefaultConfigIniPath();
  dirPath := ExtractFileDir(path);
  if (dirPath <> '') and (not DirectoryExists(dirPath)) then
    ForceDirectories(dirPath);

  ini := TIniFile.Create(path);
  try
    ini.WriteString('Paths', 'WorkspaceDir', AConfig.WorkspaceDir);
    ini.WriteString('Paths', 'BinInstallDir', AConfig.BinInstallDir);
    ini.WriteString('Source', 'RepoUrl', AConfig.RepoUrl);
    ini.WriteString('Source', 'Branch', AConfig.Branch);
    ini.WriteString('Source', 'TargetRef', AConfig.TargetRef);
    ini.WriteString('Source', 'SeedReleaseTag', AConfig.SeedReleaseTag);
    ini.WriteString('State', 'LastBuiltSha', AConfig.LastBuiltSha);
    ini.WriteBool('Options', 'FastDirectFirst', AConfig.FastDirectFirst);
    ini.WriteBool('Options', 'VerifyFixpoint', AConfig.VerifyFixpoint);
    ini.WriteBool('Options', 'InstallSymlinks', AConfig.InstallSymlinks);
    ini.WriteBool('Options', 'PasbuildBuildCompiler', AConfig.PasbuildBuildCompiler);
  finally
    ini.Free();
  end;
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
     SameText(Copy(baseVer, Length(baseVer) - Length(SnapshotSuffix) + 1, Length(SnapshotSuffix)), SnapshotSuffix) then
    Delete(baseVer, Length(baseVer) - Length(SnapshotSuffix) + 1, Length(SnapshotSuffix));
  if (baseVer[1] <> 'v') and (baseVer[1] <> 'V') then
    baseVer := 'v' + baseVer;
  if (Length(baseVer) <= Length(PreSuffix)) or
     (not SameText(Copy(baseVer, Length(baseVer) - Length(PreSuffix) + 1, Length(PreSuffix)), PreSuffix)) then
    baseVer := baseVer + PreSuffix;
  Result := baseVer;
end;

function ParseGitHubReleaseJson(const AJson, AArchSuffix: string): TRemoteReleaseInfo;
var
  rootData: TJSONData;
  rootObj, assetObj: TJSONObject;
  assetsArr: TJSONArray;
  expectedName, assetName, dlUrl, msg: string;
  i: Integer;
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
    msg := rootObj.Get('message', '');
    Result.TagName := rootObj.Get('tag_name', '');
    if Result.TagName = '' then
    begin
      if msg <> '' then
        Result.ErrorMessage := 'GitHub API: ' + msg
      else
        Result.ErrorMessage := 'Release tag_name not found in response.';
      Exit;
    end;

    Result.PublishedAt := rootObj.Get('published_at', '');
    expectedName := ExpectedReleaseTarballName(Result.TagName, AArchSuffix);

    assetsArr := rootObj.Get('assets', TJSONArray(nil));
    if assetsArr <> nil then
    begin
      for i := 0 to assetsArr.Count - 1 do
      begin
        if not (assetsArr.Items[i] is TJSONObject) then Continue;
        assetObj := TJSONObject(assetsArr.Items[i]);
        assetName := assetObj.Get('name', '');
        dlUrl := assetObj.Get('browser_download_url', '');
        if SameText(assetName, expectedName) and (dlUrl <> '') then
        begin
          Result.TarballUrl := dlUrl;
          Break;
        end;
        if (Result.TarballUrl = '') and
           (Pos(AArchSuffix, assetName) > 0) and
           (Pos('.tar.gz', assetName) > 0) and
           (dlUrl <> '') then
          Result.TarballUrl := dlUrl;
      end;
    end;

    if Result.TarballUrl = '' then
      Result.TarballUrl := 'https://github.com/graemeg/blaise/releases/download/' +
        Result.TagName + '/' + expectedName;

    Result.Valid := True;
  finally
    if rootData <> nil then
      rootData.Free();
  end;
end;

function ParseGitLsRemoteSha(const AOutput, ABranch: string): string;
var
  sl: TStringList;
  i, tabPos: Integer;
  line, shaPart, refPart, wantRef: string;
begin
  Result := '';
  if Trim(AOutput) = '' then Exit;
  wantRef := 'refs/heads/' + Trim(ABranch);

  sl := TStringList.Create();
  try
    sl.Text := AOutput;
    for i := 0 to sl.Count - 1 do
    begin
      line := Trim(sl[i]);
      if line = '' then Continue;
      tabPos := Pos(#9, line);
      if tabPos <= 0 then
        tabPos := Pos(' ', line);
      if tabPos <= 1 then Continue;

      shaPart := Trim(Copy(line, 1, tabPos - 1));
      refPart := Trim(Copy(line, tabPos + 1, Length(line)));
      if (refPart = wantRef) or ((ABranch = '') and (refPart = 'HEAD')) then
        Exit(shaPart);
    end;
    if sl.Count > 0 then
    begin
      line := Trim(sl[0]);
      tabPos := Pos(#9, line);
      if tabPos > 1 then
        Result := Trim(Copy(line, 1, tabPos - 1));
    end;
  finally
    sl.Free();
  end;
end;

function ParseBootstrapProgressLine(const ALine: string; out AStepIdx, AStepTotal: Integer; out AStepDesc: string): Boolean;
var
  s, inner: string;
  closeBrk, slashPos: Integer;
begin
  Result := False;
  AStepIdx := 0;
  AStepTotal := 0;
  AStepDesc := '';

  s := TrimLeft(ALine);
  if (s = '') or (s[1] <> '[') then Exit;
  closeBrk := Pos(']', s);
  if closeBrk <= 3 then Exit;

  inner := Copy(s, 2, closeBrk - 2);
  slashPos := Pos('/', inner);
  if slashPos <= 1 then Exit;

  if not TryStrToInt(Copy(inner, 1, slashPos - 1), AStepIdx) then Exit;
  if not TryStrToInt(Copy(inner, slashPos + 1, Length(inner)), AStepTotal) then Exit;
  if (AStepIdx <= 0) or (AStepTotal <= 0) then Exit;

  AStepDesc := Trim(Copy(s, closeBrk + 1, Length(s)));
  Result := True;
end;

function ParseRollingInstalledLine(const ALine: string; out ABinPath, AVersion: string): Boolean;
const
  Prefix = 'Installed: ';
var
  s, rest: string;
  pVer, pEnd: Integer;
begin
  Result := False;
  ABinPath := '';
  AVersion := '';

  s := Trim(ALine);
  if Copy(s, 1, Length(Prefix)) <> Prefix then Exit;
  rest := Trim(Copy(s, Length(Prefix) + 1, Length(s)));

  pVer := Pos('[version ', rest);
  if pVer > 0 then
  begin
    ABinPath := Trim(Copy(rest, 1, pVer - 1));
    rest := Copy(rest, pVer + 9, Length(rest));
    pEnd := Pos(']', rest);
    if pEnd > 0 then
      AVersion := Trim(Copy(rest, 1, pEnd - 1));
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
  fsA, fsB: TFileStream;
  bufA, bufB: array[0..ChunkSize - 1] of Byte;
  readA, readB: LongInt;
begin
  Result := False;
  AByteSize := 0;
  if (not FileExists(APathA)) or (not FileExists(APathB)) then Exit(False);

  fsA := TFileStream.Create(APathA, fmOpenRead or fmShareDenyWrite);
  try
    fsB := TFileStream.Create(APathB, fmOpenRead or fmShareDenyWrite);
    try
      if fsA.Size <> fsB.Size then Exit(False);
      AByteSize := fsA.Size;
      while fsA.Position < fsA.Size do
      begin
        readA := fsA.Read(bufA[0], ChunkSize);
        readB := fsB.Read(bufB[0], ChunkSize);
        if (readA <> readB) or (CompareByte(bufA[0], bufB[0], readA) <> 0) then
          Exit(False);
      end;
      Result := True;
    finally
      fsB.Free();
    end;
  finally
    fsA.Free();
  end;
end;

function DeleteDirectoryRecursive(const ADir: string): Boolean;
var
  cleanDir, fullPath: string;
  sr: TSearchRec;
begin
  Result := True;
  cleanDir := ExcludeTrailingPathDelimiter(ADir);
  if (cleanDir = '') or (not DirectoryExists(cleanDir)) then Exit(True);

  if FindFirst(cleanDir + '/*', faAnyFile or faSymLink, sr) = 0 then
  begin
    try
      repeat
        if (sr.Name = '.') or (sr.Name = '..') then Continue;
        fullPath := cleanDir + '/' + sr.Name;
        if ((sr.Attr and faDirectory) <> 0) and ((sr.Attr and faSymLink) = 0) then
        begin
          if not DeleteDirectoryRecursive(fullPath) then
            Result := False;
        end
        else
        begin
          if not DeleteFile(fullPath) then
            Result := False;
        end;
      until FindNext(sr) <> 0;
    finally
      FindClose(sr);
    end;
  end;
  if not RemoveDir(cleanDir) then
    Result := False;
end;

end.
