// blaiseupdater.worker.pas — pure-Pascal bootstrap, fixpoint, and async pipeline
// Copyright (c) 2026 Dio Affriza — SPDX-License-Identifier: MPL-2.0

unit BlaiseUpdater.Worker;

interface

uses
  Classes, SysUtils, Math, StrUtils, Generics.Collections,
  IO.Files, IO.Process,
  Floria.Toolkit.Types,
  BlaiseUpdater.Model;

type
  TUpdaterEventKind = (
    ueLog,
    uePhase,
    ueProgress,
    ueBuiltCommit,
    ueCheckDone,
    uePipelineDone
  );

  TUpdaterEvent = record
    Kind      : TUpdaterEventKind;
    Target    : TUpdaterTarget;
    Text      : string;
    Phase     : TUpdaterPhase;
    Progress  : Float64;
    Success   : Boolean;
    Status    : TLocalBlaiseStatus;
    AllStatus : TAllTargetStatus;
  end;

  TUpdaterEventArray = array of TUpdaterEvent;

  TUpdaterThreadBase = class(TThread)
  private
    FQueueLock     : TCriticalSection;
    FProcessLock   : TCriticalSection;
    FEvents        : TUpdaterEventArray;
    FAbortRequested: Boolean;
    FActiveProcess : TSubprocess;
  protected
    procedure PushEvent(const AEv: TUpdaterEvent);
    procedure EmitLog(const ALine: string);
    procedure EmitPhase(APhase: TUpdaterPhase; AProgress: Float64 = -1.0);
    procedure EmitProgress(AProgress: Float64);
    procedure EmitBuiltCommit(const ASha: string; ATarget: TUpdaterTarget = utBlaise);
    function  IsAbortRequested(): Boolean;
    function  RunStreamingCommand(const AExecutable: string; const AParams: array of string;
      const ACwd: string; const AExtraEnv: string = ''): Int32;
    function  RunCaptureWithEnv(const AExecutable: string; const AParams: array of string;
      const ACwd, AExtraEnv: string; out AOutput: string): Int32;
  public
    constructor Create();
    destructor Destroy(); override;

    procedure RequestAbort();
    function  DrainEvents(): TUpdaterEventArray;
  end;

  TUpdaterCheckWorker = class(TUpdaterThreadBase)
  private
    FConfig     : TUpdaterConfig;
    FFetchRemote: Boolean;
    function CheckSingleTarget(ATarget: TUpdaterTarget): TLocalBlaiseStatus;
  protected
    procedure Execute(); override;
  public
    constructor Create(const AConfig: TUpdaterConfig; AFetchRemote: Boolean = True);
  end;

  TUpdaterPipelineWorker = class(TUpdaterThreadBase)
  private
    FConfig         : TUpdaterConfig;
    FLocalOnly      : Boolean;
    FRollingPreBin  : string;
    FRollingVersion : string;
    FTargetSha      : string;
    FBlaiseUISha    : string;
    FHexagramSha    : string;

    function  CompileCompilerBinary(const ACompilerBin, ATreeRoot, AOutputBin: string;
      out AErrSummary: string): Boolean;
    function  RunSmokeProbe(const ACompilerBin, ATreeRoot: string): Boolean;
    function  EnsureTargetRepoSynced(ATarget: TUpdaterTarget; AAllowUnpackedLocal: Boolean;
      out AOutSha: string): Boolean;
    function  EnsureRepoSynced(): Boolean;
    function  EnsureSeedRelease(out ASeedTag: string): Boolean;
    function  TryDirectOneStepBuild(const ASeedTag: string): Boolean;
    function  RunPascalRollingBootstrap(const ASeedTag: string): Boolean;
    function  BuildCompilerStage(): Boolean;
    function  RunPascalFixpointCheck(): Boolean;
    function  InstallBinariesAndCfg(const ASeedTag: string): Boolean;
    function  ResolveActiveCompiler(): string;
    function  RunPasbuildGoalForTarget(ATarget: TUpdaterTarget; const AGoal, ACompilerBin: string;
      ANoIncremental: Boolean): Boolean;
    function  RunBlaiseUIPipeline(): Boolean;
    function  RunHexagramPipeline(): Boolean;
    procedure RunDryRunPipeline();
  protected
    procedure Execute(); override;
  public
    constructor Create(const AConfig: TUpdaterConfig; ALocalOnly: Boolean = False);
  end;

function InspectTargetStatus(const AConfig: TUpdaterConfig; ATarget: TUpdaterTarget): TLocalBlaiseStatus;
function InspectAllTargetsStatus(const AConfig: TUpdaterConfig): TAllTargetStatus;
function InspectLocalStatus(const AConfig: TUpdaterConfig): TLocalBlaiseStatus;
function FindActiveBlaiseBinary(const AConfig: TUpdaterConfig): string;
function FindInstalledPasbuildPackageDir(const APkgName, AVersionHint: string): string;
function DeriveGitHubApiLatestReleaseUrl(const ARepoUrl: string): string;
function FindPasbuildExecutable(): string;
function ReadCompilerVersionFromSource(const AWorkspaceDir: string): string;
function RunCaptureCommand(const AExecutable: string; const AParams: array of string;
  const ACwd: string; out AOutput: string): Int32;
function GetCurrentPid(): Int32;

implementation

{$IFDEF WINDOWS}
function win32_GetCurrentProcessId(): UInt32; cdecl; external 'kernel32' name 'GetCurrentProcessId';
{$ELSE}
function libc_getpid(): Int32; external name 'getpid';
{$ENDIF}

function GetCurrentPid(): Int32;
begin
  {$IFDEF WINDOWS}
  Result := Int32(win32_GetCurrentProcessId());
  {$ELSE}
  Result := libc_getpid();
  {$ENDIF}
end;

procedure ClearUpdaterEvent(out AEv: TUpdaterEvent);
begin
  AEv.Kind := ueLog;
  AEv.Target := utBlaise;
  AEv.Text := '';
  AEv.Phase := upIdle;
  AEv.Progress := 0.0;
  AEv.Success := False;
  ClearLocalBlaiseStatus(AEv.Status);
  ClearAllTargetStatus(AEv.AllStatus);
end;

procedure ConfigureSubprocess(AProc: TSubprocess; const AParams: array of string;
  const ACwd, AExtraEnv: string);
var
  i, eqPos: Int32;
  envKey, envVal: string;
begin
  for i := Low(AParams) to High(AParams) do
    AProc.Args.Add(AParams[i]);
  if (ACwd <> '') and DirectoryExists(ACwd) then
    AProc.WorkingDirectory := ACwd;
  if AExtraEnv <> '' then
  begin
    eqPos := Pos('=', AExtraEnv);
    if eqPos > 0 then
    begin
      envKey := Copy(AExtraEnv, 0, eqPos);
      envVal := Copy(AExtraEnv, eqPos + 1, Length(AExtraEnv) - eqPos - 1);
      AProc.Environment[envKey] := envVal;
    end;
  end;
end;

function CompareSemVerTags(const AA, AB: string): Int32;
var
  sa, sb: string;
  pa, pb: TList<string>;
  i, na, nb, maxParts, dashPos: Int32;
  aPre, bPre: Boolean;
begin
  sa := Trim(AA);
  sb := Trim(AB);
  if (Length(sa) > 0) and ((sa[0] = Ord('v')) or (sa[0] = Ord('V'))) then
    Delete(sa, 0, 1);
  if (Length(sb) > 0) and ((sb[0] = Ord('v')) or (sb[0] = Ord('V'))) then
    Delete(sb, 0, 1);

  dashPos := Pos('-', sa);
  aPre := dashPos >= 0;
  if aPre then sa := Copy(sa, 0, dashPos);

  dashPos := Pos('-', sb);
  bPre := dashPos >= 0;
  if bPre then sb := Copy(sb, 0, dashPos);

  pa := SplitChar(sa, Ord('.'));
  pb := SplitChar(sb, Ord('.'));

  maxParts := Max(pa.Count, pb.Count);
  for i := 0 to maxParts - 1 do
  begin
    if (i < pa.Count) and TryStrToInt(pa[i], na) then else na := 0;
    if (i < pb.Count) and TryStrToInt(pb[i], nb) then else nb := 0;
    if na <> nb then
    begin
      if na < nb then Exit(-1) else Exit(1);
    end;
  end;

  if aPre <> bPre then
  begin
    if aPre then Exit(-1) else Exit(1);
  end;
  Result := 0;
end;

function RunCaptureCommand(const AExecutable: string; const AParams: array of string;
  const ACwd: string; out AOutput: string): Int32;
var
  proc: TSubprocess;
  outChunk, errChunk: string;
  sb: TStringBuilder;
begin
  Result := -1;
  AOutput := '';
  proc := TSubprocess.Create(AExecutable);
  sb := TStringBuilder.Create();
  try
    ConfigureSubprocess(proc, AParams, ACwd, '');
    try
      proc.Start();
      while proc.Read(25, outChunk, errChunk) do
      begin
        if outChunk <> '' then sb.Append(outChunk);
        if errChunk <> '' then sb.Append(errChunk);
      end;
      Result := proc.WaitForExit();
      AOutput := sb.ToString();
    except
      on E: Exception do
      begin
        AOutput := E.Message;
        Result := -1;
      end;
    end;
  finally
    proc := nil;
  end;
end;

function IsExecutableFile(const APath: string): Boolean;
begin
  {$IFDEF WINDOWS}
  Result := (APath <> '') and (GetFileKind(APath, True) = fkFile);
  {$ELSE}
  Result := (APath <> '') and (GetFileKind(APath, True) = fkFile) and IsExecutable(APath);
  {$ENDIF}
end;

function FindExecutableInPath(const AExeName: string): string;
var
  pathEnv, candidate: string;
  parts: TList<string>;
  i: Int32;
begin
  Result := '';
  pathEnv := GetEnvironmentVariable('PATH');
  if pathEnv = '' then Exit;
  {$IFDEF WINDOWS}
  parts := SplitChar(pathEnv, Ord(';'));
  {$ELSE}
  parts := SplitChar(pathEnv, Ord(':'));
  {$ENDIF}
  for i := 0 to parts.Count - 1 do
  begin
    if Trim(parts[i]) = '' then Continue;
    candidate := IncludeTrailingPathDelimiter(parts[i]) + AExeName;
    if IsExecutableFile(candidate) then
      Exit(candidate);
    {$IFDEF WINDOWS}
    if (Pos('.exe', LowerCase(AExeName)) < 0) and IsExecutableFile(candidate + '.exe') then
      Exit(candidate + '.exe');
    {$ENDIF}
  end;
end;

function FindPasbuildExecutable(): string;
var
  candidate, homeDir: string;
begin
  Result := FindExecutableInPath('pasbuild');
  if Result <> '' then Exit;

  homeDir := IncludeTrailingPathDelimiter(GetUserHomeDir());
  {$IFDEF WINDOWS}
  candidate := homeDir + 'blaise\pasbuild\pasbuild.exe';
  if IsExecutableFile(candidate) then Exit(candidate);
  candidate := homeDir + '.local\bin\pasbuild.exe';
  if IsExecutableFile(candidate) then Exit(candidate);
  {$ELSE}
  candidate := homeDir + 'blaise/pasbuild/pasbuild';
  if IsExecutableFile(candidate) then Exit(candidate);

  candidate := homeDir + '.local/bin/pasbuild';
  if IsExecutableFile(candidate) then Exit(candidate);
  {$ENDIF}
end;

function FindInstalledPasbuildPackageDir(const APkgName, AVersionHint: string): string;
var
  repoBase, pkgDir, verDir, chosenVer: string;
  entries: TList<TDirEntry>;
  i: Int32;
begin
  Result := '';
  repoBase := IncludeTrailingPathDelimiter(GetUserHomeDir()) + '.pasbuild/repository/';
  pkgDir := repoBase + APkgName;
  if not DirectoryExists(pkgDir) then Exit;

  if (AVersionHint <> '') and DirectoryExists(pkgDir + '/' + AVersionHint) then
    verDir := pkgDir + '/' + AVersionHint
  else
  begin
    chosenVer := '';
    try
      entries := ListDirectory(pkgDir);
      for i := 0 to entries.Count - 1 do
      begin
        if (entries[i].Kind = fkDirectory) and (entries[i].Name <> '') and (entries[i].Name[0] <> Ord('.')) then
          chosenVer := entries[i].Name;
      end;
    except
      chosenVer := '';
    end;
    if chosenVer = '' then Exit;
    verDir := pkgDir + '/' + chosenVer;
  end;

  // Return first compiler-target subfolder inside version dir if present, else version dir itself
  try
    entries := ListDirectory(verDir);
    for i := 0 to entries.Count - 1 do
    begin
      if (entries[i].Kind = fkDirectory) and (entries[i].Name <> '') and (entries[i].Name[0] <> Ord('.')) then
        Exit(verDir + '/' + entries[i].Name);
    end;
  except
  end;
  Result := verDir;
end;

function DeriveGitHubApiLatestReleaseUrl(const ARepoUrl: string): string;
var
  s, ownerRepo: string;
  p: Int32;
begin
  s := Trim(ARepoUrl);
  if (Length(s) > 4) and SameText(Copy(s, Length(s) - 4, 4), '.git') then
    Delete(s, Length(s) - 4, 4);
  if (s <> '') and (s[Length(s) - 1] = Ord('/')) then
    Delete(s, Length(s) - 1, 1);

  ownerRepo := 'graemeg/blaise';
  p := Pos('github.com/', s);
  if p >= 0 then
    ownerRepo := Copy(s, p + 11, Length(s) - p - 11)
  else
  begin
    p := Pos('github.com:', s);
    if p >= 0 then
      ownerRepo := Copy(s, p + 11, Length(s) - p - 11);
  end;

  Result := 'https://api.github.com/repos/' + ownerRepo + '/releases/latest';
end;

function ReadCompilerVersionFromSource(const AWorkspaceDir: string): string;
var
  pasPath, content, line: string;
  lines: TList<string>;
  i, p, q: Int32;
begin
  Result := '';
  pasPath := IncludeTrailingPathDelimiter(AWorkspaceDir) + 'compiler/src/main/pascal/Blaise.pas';
  if not FileExists(pasPath) then Exit;

  try
    content := FtReadTextFile(pasPath);
  except
    Exit;
  end;

  lines := SplitLines(content);
  for i := 0 to Min(lines.Count - 1, 140) do
  begin
    line := Trim(lines[i]);
    p := Pos('Version = ''', line);
    if p >= 0 then
    begin
      line := Copy(line, p + 11, Length(line) - p - 11);
      q := Pos('''', line);
      if q >= 0 then
        Exit(Copy(line, 0, q));
    end;
  end;
end;

procedure InspectGitWorkspace(const AWs: string; var AStatus: TLocalBlaiseStatus);
var
  outStr: string;
  barPos: Int32;
begin
  AStatus.WorkspaceExists := (AWs <> '') and DirectoryExists(AWs);
  AStatus.IsGitRepo := AStatus.WorkspaceExists and DirectoryExists(AWs + '/.git');
  AStatus.PasbuildPath := FindPasbuildExecutable();

  if not AStatus.IsGitRepo then Exit;

  if RunCaptureCommand('git', ['-C', AWs, 'rev-parse', '--abbrev-ref', 'HEAD'], '', outStr) = 0 then
    AStatus.CurrentBranch := Trim(outStr);
  if RunCaptureCommand('git', ['-C', AWs, 'rev-parse', 'HEAD'], '', outStr) = 0 then
    AStatus.LocalCommitFull := Trim(outStr);
  if RunCaptureCommand('git', ['-C', AWs, 'log', '-1', '--format=%h|%s'], '', outStr) = 0 then
  begin
    outStr := Trim(outStr);
    barPos := Pos('|', outStr);
    if barPos >= 0 then
    begin
      AStatus.LocalCommitShort := Copy(outStr, 0, barPos);
      AStatus.LocalCommitSubject := Copy(outStr, barPos + 1, Length(outStr) - barPos - 1);
    end
    else
      AStatus.LocalCommitShort := outStr;
  end;
  if RunCaptureCommand('git', ['-C', AWs, 'describe', '--tags', '--exact-match', 'HEAD'], '', outStr) = 0 then
    AStatus.LocalDescribeTag := Trim(outStr);
end;

procedure InspectBlaiseBinaryArtifacts(const AWs: string; var AStatus: TLocalBlaiseStatus);
var
  relDir, binPath, outStr, tag: string;
  entries: TList<TDirEntry>;
  tagsList: TList<string>;
  i: Int32;
  isDir: Boolean;
begin
  tagsList := TList<string>.Create();
  relDir := AWs + '/releases';
  if DirectoryExists(relDir) then
  begin
    try
      entries := ListDirectory(relDir);
      for i := 0 to entries.Count - 1 do
      begin
        if (Length(entries[i].Name) = 0) or (entries[i].Name[0] <> Ord('v')) then
          Continue;
        isDir := (entries[i].Kind = fkDirectory) or
          ((entries[i].Kind = fkSymlink) and (GetFileKind(relDir + '/' + entries[i].Name, True) = fkDirectory));
        if isDir then
        begin
          binPath := relDir + '/' + entries[i].Name + '/blaise';
          if IsExecutableFile(binPath) then
            tagsList.Add(entries[i].Name);
        end;
      end;
    except
    end;
  end;

  for i := 0 to tagsList.Count - 1 do
  begin
    tag := tagsList[i];
    if Pos('-pre', tag) >= 0 then
    begin
      if (AStatus.LatestPreTag = '') or (CompareSemVerTags(tag, AStatus.LatestPreTag) > 0) then
        AStatus.LatestPreTag := tag;
    end
    else
    begin
      if (AStatus.LatestLocalReleaseTag = '') or (CompareSemVerTags(tag, AStatus.LatestLocalReleaseTag) > 0) then
        AStatus.LatestLocalReleaseTag := tag;
    end;
    if AStatus.AvailableSeedTags <> '' then
      AStatus.AvailableSeedTags := AStatus.AvailableSeedTags + ',';
    AStatus.AvailableSeedTags := AStatus.AvailableSeedTags + tag;
  end;

  if IsExecutableFile(AWs + '/compiler/target/blaise') then
    AStatus.CompilerTargetBinary := AWs + '/compiler/target/blaise';

  if (AStatus.LatestPreTag <> '') and IsExecutableFile(AWs + '/releases/' + AStatus.LatestPreTag + '/blaise') then
    AStatus.ActiveBinaryPath := AWs + '/releases/' + AStatus.LatestPreTag + '/blaise'
  else if AStatus.CompilerTargetBinary <> '' then
    AStatus.ActiveBinaryPath := AStatus.CompilerTargetBinary
  else if (AStatus.LatestLocalReleaseTag <> '') and IsExecutableFile(AWs + '/releases/' + AStatus.LatestLocalReleaseTag + '/blaise') then
    AStatus.ActiveBinaryPath := AWs + '/releases/' + AStatus.LatestLocalReleaseTag + '/blaise';

  if AStatus.ActiveBinaryPath <> '' then
  begin
    if RunCaptureCommand(AStatus.ActiveBinaryPath, ['--version'], '', outStr) = 0 then
      AStatus.ActiveBinaryVersion := Trim(outStr);
  end;
  if AStatus.ActiveBinaryVersion = '' then
    AStatus.ActiveBinaryVersion := ReadCompilerVersionFromSource(AWs);
  AStatus.ProjectVersion := AStatus.ActiveBinaryVersion;
end;

function FindActiveBlaiseBinary(const AConfig: TUpdaterConfig): string;
var
  binDir, candidate: string;
  st: TLocalBlaiseStatus;
begin
  binDir := ExcludeTrailingPathDelimiter(ExpandHomePath(AConfig.BinInstallDir));
  if binDir <> '' then
  begin
    candidate := binDir + '/blaise';
    if IsExecutableFile(candidate) then
      Exit(candidate);
  end;

  ClearLocalBlaiseStatus(st);
  InspectBlaiseBinaryArtifacts(ExcludeTrailingPathDelimiter(ExpandHomePath(AConfig.WorkspaceDir)), st);
  if IsExecutableFile(st.ActiveBinaryPath) then
    Exit(st.ActiveBinaryPath);

  Result := FindExecutableInPath('blaise');
end;

function InspectTargetStatus(const AConfig: TUpdaterConfig; ATarget: TUpdaterTarget): TLocalBlaiseStatus;
var
  view: TComponentRepoConfig;
  ws, pkgDir, appBin, cliBin, binDir, compilerBin: string;
begin
  ClearLocalBlaiseStatus(Result);
  Result.Target := ATarget;
  Result.BehindCount := -1;

  view := GetTargetRepoView(AConfig, ATarget);
  ws := ExcludeTrailingPathDelimiter(ExpandHomePath(view.WorkspaceDir));
  InspectGitWorkspace(ws, Result);

  case ATarget of
    utBlaise:
      InspectBlaiseBinaryArtifacts(ws, Result);

    utBlaiseUI:
      begin
        Result.ProjectVersion := ReadProjectXmlVersion(ws);
        pkgDir := FindInstalledPasbuildPackageDir('bui-toolkit', Result.ProjectVersion);
        if pkgDir = '' then
          pkgDir := FindInstalledPasbuildPackageDir('bui-core', Result.ProjectVersion);
        if pkgDir <> '' then
        begin
          Result.ActiveBinaryPath := pkgDir;
          Result.ActiveBinaryVersion := ExtractFileName(pkgDir);
          Result.DependencySummary := 'Installed in ~/.pasbuild/repository';
        end
        else
          Result.DependencySummary := 'Not installed in ~/.pasbuild/repository';
      end;

    utHexagram:
      begin
        Result.ProjectVersion := ReadProjectXmlVersion(ws);
        appBin := ws + '/app/target/hexagram';
        cliBin := ws + '/cli/target/hexagram-cli';
        if IsExecutableFile(appBin) then
        begin
          Result.ActiveBinaryPath := appBin;
          if Result.ProjectVersion <> '' then
            Result.ActiveBinaryVersion := Result.ProjectVersion
          else
            Result.ActiveBinaryVersion := 'built';
          if IsExecutableFile(cliBin) then
            Result.ActiveBinaryVersion := Result.ActiveBinaryVersion + ' + cli';
        end;

        binDir := ExcludeTrailingPathDelimiter(ExpandHomePath(AConfig.BinInstallDir));
        compilerBin := FindActiveBlaiseBinary(AConfig);
        pkgDir := FindInstalledPasbuildPackageDir('bui-widgets', '');
        if (compilerBin <> '') and (pkgDir <> '') then
          Result.DependencySummary := 'Deps ready (blaise + BlaiseUI)'
        else if compilerBin = '' then
          Result.DependencySummary := 'Missing Blaise compiler'
        else
          Result.DependencySummary := 'Missing BlaiseUI (install BlaiseUI first)';

        if (binDir <> '') and IsExecutableFile(binDir + '/hexagram') then
          Result.DependencySummary := Result.DependencySummary + ' | linked in BinDir';
      end;
  end;
end;

function InspectAllTargetsStatus(const AConfig: TUpdaterConfig): TAllTargetStatus;
var
  t: TUpdaterTarget;
begin
  ClearAllTargetStatus(Result);
  for t := Low(TUpdaterTarget) to High(TUpdaterTarget) do
    Result.Items[Ord(t)] := InspectTargetStatus(AConfig, t);
end;

function InspectLocalStatus(const AConfig: TUpdaterConfig): TLocalBlaiseStatus;
begin
  Result := InspectTargetStatus(AConfig, utBlaise);
end;

procedure CopyBinaryWithMode(const ASrc, ADst: string; AOverwrite: Boolean);
begin
  if not FileExists(ASrc) then Exit;
  if (not AOverwrite) and FileExists(ADst) then Exit;
  CopyFile(ASrc, ADst, True);
  SetPermissions(ADst, $1ED);
end;

procedure EnsureSymlink(const ATarget, ALinkPath: string);
begin
  if GetFileKind(ALinkPath, False) <> fkNone then
    DeleteFile(ALinkPath);
  CreateSymlink(ATarget, ALinkPath);
end;

{ TUpdaterThreadBase }

constructor TUpdaterThreadBase.Create();
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FQueueLock := TCriticalSection.Create();
  FProcessLock := TCriticalSection.Create();
  SetLength(FEvents, 0);
  FAbortRequested := False;
  FActiveProcess := nil;
end;

destructor TUpdaterThreadBase.Destroy();
begin
  RequestAbort();
  if not Finished then
    WaitFor();
  FProcessLock := nil;
  FQueueLock := nil;
  inherited Destroy();
end;

procedure TUpdaterThreadBase.PushEvent(const AEv: TUpdaterEvent);
var
  n: Int32;
begin
  FQueueLock.Enter();
  try
    n := Length(FEvents);
    SetLength(FEvents, n + 1);
    FEvents[n] := AEv;
  finally
    FQueueLock.Leave();
  end;
end;

procedure TUpdaterThreadBase.EmitLog(const ALine: string);
var
  ev: TUpdaterEvent;
begin
  ClearUpdaterEvent(ev);
  ev.Kind := ueLog;
  ev.Text := ALine;
  PushEvent(ev);
end;

procedure TUpdaterThreadBase.EmitPhase(APhase: TUpdaterPhase; AProgress: Float64);
var
  ev: TUpdaterEvent;
begin
  ClearUpdaterEvent(ev);
  ev.Kind := uePhase;
  ev.Phase := APhase;
  ev.Progress := AProgress;
  ev.Text := PhaseToLabel(APhase);
  PushEvent(ev);
end;

procedure TUpdaterThreadBase.EmitProgress(AProgress: Float64);
var
  ev: TUpdaterEvent;
begin
  ClearUpdaterEvent(ev);
  ev.Kind := ueProgress;
  ev.Progress := AProgress;
  PushEvent(ev);
end;

procedure TUpdaterThreadBase.EmitBuiltCommit(const ASha: string; ATarget: TUpdaterTarget);
var
  ev: TUpdaterEvent;
begin
  ClearUpdaterEvent(ev);
  ev.Kind := ueBuiltCommit;
  ev.Target := ATarget;
  ev.Text := ASha;
  PushEvent(ev);
end;

function TUpdaterThreadBase.IsAbortRequested(): Boolean;
begin
  Result := FAbortRequested or Terminated;
end;

procedure TUpdaterThreadBase.RequestAbort();
begin
  FAbortRequested := True;
  FProcessLock.Enter();
  try
    if FActiveProcess <> nil then
    begin
      try
        if FActiveProcess.Running() then
          FActiveProcess.Terminate();
      except
      end;
    end;
  finally
    FProcessLock.Leave();
  end;
end;

function TUpdaterThreadBase.DrainEvents(): TUpdaterEventArray;
begin
  FQueueLock.Enter();
  try
    Result := FEvents;
    SetLength(FEvents, 0);
  finally
    FQueueLock.Leave();
  end;
end;

function TUpdaterThreadBase.RunCaptureWithEnv(const AExecutable: string;
  const AParams: array of string; const ACwd, AExtraEnv: string; out AOutput: string): Int32;
var
  proc: TSubprocess;
  outChunk, errChunk: string;
  sb: TStringBuilder;
begin
  Result := -1;
  AOutput := '';
  if IsAbortRequested() then Exit(-2);

  proc := TSubprocess.Create(AExecutable);
  sb := TStringBuilder.Create();
  try
    ConfigureSubprocess(proc, AParams, ACwd, AExtraEnv);

    FProcessLock.Enter();
    try
      FActiveProcess := proc;
    finally
      FProcessLock.Leave();
    end;

    try
      proc.Start();
      while proc.Read(25, outChunk, errChunk) do
      begin
        if outChunk <> '' then sb.Append(outChunk);
        if errChunk <> '' then sb.Append(errChunk);
        if IsAbortRequested() then
        begin
          proc.Terminate();
          Break;
        end;
      end;

      Result := proc.WaitForExit();
      if IsAbortRequested() then
        Result := -2;
      AOutput := sb.ToString();
    except
      on E: Exception do
      begin
        AOutput := E.Message;
        Result := -1;
      end;
    end;
  finally
    FProcessLock.Enter();
    try
      FActiveProcess := nil;
    finally
      FProcessLock.Leave();
    end;
    proc := nil;
  end;
end;

function TUpdaterThreadBase.RunStreamingCommand(const AExecutable: string;
  const AParams: array of string; const ACwd: string; const AExtraEnv: string): Int32;
var
  proc: TSubprocess;
  nlPos: Int32;
  outChunk, errChunk, pending, line: string;
begin
  Result := -1;
  if IsAbortRequested() then Exit(-2);

  proc := TSubprocess.Create(AExecutable);
  try
    ConfigureSubprocess(proc, AParams, ACwd, AExtraEnv);

    FProcessLock.Enter();
    try
      FActiveProcess := proc;
    finally
      FProcessLock.Leave();
    end;

    try
      proc.Start();
      pending := '';
      while proc.Read(25, outChunk, errChunk) do
      begin
        if outChunk <> '' then pending := pending + outChunk;
        if errChunk <> '' then pending := pending + errChunk;

        while True do
        begin
          nlPos := Pos(#10, pending);
          if nlPos < 0 then Break;
          line := TrimRight(Copy(pending, 0, nlPos));
          Delete(pending, 0, nlPos + 1);
          if line <> '' then
            EmitLog(line);
        end;

        if IsAbortRequested() then
        begin
          proc.Terminate();
          Break;
        end;
      end;

      if Trim(pending) <> '' then
        EmitLog(TrimRight(pending));

      Result := proc.WaitForExit();
      if IsAbortRequested() then
        Result := -2;
    except
      on E: Exception do
      begin
        EmitLog('ERROR running ' + AExecutable + ': ' + E.Message);
        Result := -1;
      end;
    end;
  finally
    FProcessLock.Enter();
    try
      FActiveProcess := nil;
    finally
      FProcessLock.Leave();
    end;
    proc := nil;
  end;
end;

{ TUpdaterCheckWorker }

constructor TUpdaterCheckWorker.Create(const AConfig: TUpdaterConfig; AFetchRemote: Boolean);
begin
  inherited Create();
  FConfig := AConfig;
  FFetchRemote := AFetchRemote;
end;

function TUpdaterCheckWorker.CheckSingleTarget(ATarget: TUpdaterTarget): TLocalBlaiseStatus;
var
  view: TComponentRepoConfig;
  ws, jsonOut, lsOut, apiUrl, cntOut, tagPrefix: string;
  relInfo: TRemoteReleaseInfo;
  rc: Int32;
begin
  view := GetTargetRepoView(FConfig, ATarget);
  ws := ExcludeTrailingPathDelimiter(ExpandHomePath(view.WorkspaceDir));
  tagPrefix := '[' + TargetShortName(ATarget) + ']';

  if FConfig.DryRun then
  begin
    Result := InspectTargetStatus(FConfig, ATarget);
    if ATarget = utBlaise then
      Result.RemoteLatestTag := 'v0.16.2'
    else
      Result.RemoteLatestTag := '';
    Result.RemoteHeadShort := 'a25a5fce';
    Result.UpdateAvailable := False;
    Exit;
  end;

  Result := InspectTargetStatus(FConfig, ATarget);
  if FFetchRemote and (not IsAbortRequested()) and (Trim(view.RepoUrl) <> '') then
  begin
    if ATarget = utBlaise then
    begin
      EmitLog('[check] ' + tagPrefix + ' Querying GitHub releases API...');
      apiUrl := DeriveGitHubApiLatestReleaseUrl(view.RepoUrl);
      rc := RunCaptureCommand('curl', ['-fsSL', '-m', '10',
        '-H', 'Accept: application/vnd.github+json',
        '-H', 'User-Agent: kirana-blaise-updater',
        apiUrl], '', jsonOut);
      if rc = 0 then
      begin
        relInfo := ParseGitHubReleaseJson(jsonOut, DetectHostPlatformSuffix());
        if relInfo.Valid then
        begin
          Result.RemoteLatestTag := relInfo.TagName;
          Result.RemoteTarballUrl := relInfo.TarballUrl;
          EmitLog('[check] ' + tagPrefix + ' Latest GitHub release: ' + relInfo.TagName);
        end
        else
          EmitLog('[check] ' + tagPrefix + ' GitHub release parse note: ' + relInfo.ErrorMessage);
      end
      else
        EmitLog('[check] ' + tagPrefix + ' Could not query GitHub Releases API (offline or rate-limited).');
    end;

    EmitLog('[check] ' + tagPrefix + ' Querying remote git branch head (' + view.Branch + ')...');
    rc := RunCaptureCommand('git', ['ls-remote', view.RepoUrl, 'refs/heads/' + view.Branch], '', lsOut);
    if rc = 0 then
    begin
      Result.RemoteHeadFull := ParseGitLsRemoteSha(lsOut, view.Branch);
      if Length(Result.RemoteHeadFull) >= 8 then
        Result.RemoteHeadShort := Copy(Result.RemoteHeadFull, 0, 8)
      else
        Result.RemoteHeadShort := Result.RemoteHeadFull;

      if Result.RemoteHeadFull <> '' then
      begin
        EmitLog('[check] ' + tagPrefix + ' Remote ' + view.Branch + ' HEAD: ' + Result.RemoteHeadShort);
        if Result.IsGitRepo and (Result.LocalCommitShort <> '') then
        begin
          Result.UpdateAvailable := not SameText(Result.LocalCommitShort,
            Copy(Result.RemoteHeadFull, 0, Length(Result.LocalCommitShort)));
          if Result.UpdateAvailable and
             (RunCaptureCommand('git', ['-C', ws, 'rev-list', '--count', 'HEAD..' + Result.RemoteHeadFull],
               '', cntOut) = 0) then
            TryStrToInt(Trim(cntOut), Result.BehindCount);
        end
        else
          Result.UpdateAvailable := True;
      end;
    end
    else
      EmitLog('[check] ' + tagPrefix + ' git ls-remote failed (check network connectivity).');
  end;
end;

procedure TUpdaterCheckWorker.Execute();
var
  allSt: TAllTargetStatus;
  t: TUpdaterTarget;
  ev: TUpdaterEvent;
begin
  EmitPhase(upChecking, 0.1);
  ClearAllTargetStatus(allSt);

  for t := Low(TUpdaterTarget) to High(TUpdaterTarget) do
  begin
    if IsAbortRequested() then Break;
    allSt.Items[Ord(t)] := CheckSingleTarget(t);
    EmitProgress(0.1 + 0.3 * Float64(Ord(t) + 1));
  end;

  ClearUpdaterEvent(ev);
  ev.Kind := ueCheckDone;
  ev.Success := True;
  ev.Status := allSt.Items[Ord(utBlaise)];
  ev.AllStatus := allSt;
  PushEvent(ev);
end;

{ TUpdaterPipelineWorker }

constructor TUpdaterPipelineWorker.Create(const AConfig: TUpdaterConfig; ALocalOnly: Boolean);
begin
  inherited Create();
  FConfig := AConfig;
  FLocalOnly := ALocalOnly;
  FRollingPreBin := '';
  FRollingVersion := '';
  FTargetSha := '';
  FBlaiseUISha := '';
  FHexagramSha := '';
end;

function DirectoryHasFiles(const ADir: string): Boolean;
var
  entries: TList<TDirEntry>;
begin
  Result := False;
  if not DirectoryExists(ADir) then Exit(False);
  try
    entries := ListDirectory(ADir);
    Result := entries.Count > 0;
  except
    Result := False;
  end;
end;

function FirstLines(const AStr: string; AMaxLines: Int32): string;
var
  lines: TList<string>;
  i: Int32;
begin
  Result := '';
  if Trim(AStr) = '' then Exit;
  lines := SplitLines(AStr);
  for i := 0 to Min(lines.Count - 1, AMaxLines - 1) do
  begin
    if Result <> '' then Result := Result + LineEnding;
    Result := Result + '      ' + lines[i];
  end;
end;

function TUpdaterPipelineWorker.CompileCompilerBinary(const ACompilerBin, ATreeRoot, AOutputBin: string;
  out AErrSummary: string): Boolean;
var
  srcPath, unitComp, unitStd, outDir, outText: string;
  rc: Int32;
begin
  Result := False;
  AErrSummary := '';
  if not IsExecutableFile(ACompilerBin) then
  begin
    AErrSummary := 'Compiler not executable: ' + ACompilerBin;
    Exit(False);
  end;

  outDir := ExtractFileDir(AOutputBin);
  if outDir <> '' then
    ForceDirectories(outDir);

  srcPath := ExcludeTrailingPathDelimiter(ATreeRoot) + '/compiler/src/main/pascal/Blaise.pas';
  unitComp := ExcludeTrailingPathDelimiter(ATreeRoot) + '/compiler/src/main/pascal';
  unitStd := ExcludeTrailingPathDelimiter(ATreeRoot) + '/stdlib/src/main/pascal';

  rc := RunCaptureWithEnv(ACompilerBin,
    ['--source', srcPath,
     '--unit-path', unitComp,
     '--unit-path', unitStd,
     '--backend', 'native',
     '--output', AOutputBin],
    ATreeRoot,
    'BLAISE_RTL_SRC=' + unitComp,
    outText);

  if (rc <> 0) or (not IsExecutableFile(AOutputBin)) then
  begin
    AErrSummary := FirstLines(outText, 6);
    if AErrSummary = '' then
      AErrSummary := 'exit code ' + IntToStr(rc);
    Exit(False);
  end;
  Result := True;
end;

function TUpdaterPipelineWorker.RunSmokeProbe(const ACompilerBin, ATreeRoot: string): Boolean;
var
  tmpDir, pasPath, exePath, unitComp, unitStd, outText, smokeSrc: string;
  rc: Int32;
begin
  Result := False;
  tmpDir := IncludeTrailingPathDelimiter(GetTempDir()) + Format('blaise_smoke_%d_%d', [GetCurrentPid(), Random(100000)]);
  ForceDirectories(tmpDir);
  pasPath := tmpDir + '/smoke.pas';
  exePath := tmpDir + '/smoke';
  unitComp := ExcludeTrailingPathDelimiter(ATreeRoot) + '/compiler/src/main/pascal';
  unitStd := ExcludeTrailingPathDelimiter(ATreeRoot) + '/stdlib/src/main/pascal';

  try
    smokeSrc :=
      'program P;' + LineEnding +
      'var X: Int64;' + LineEnding +
      'begin' + LineEnding +
      '  X := 6 * 7;' + LineEnding +
      '  WriteLn(X)' + LineEnding +
      'end.' + LineEnding;
    FtWriteTextFile(pasPath, smokeSrc);

    rc := RunCaptureWithEnv(ACompilerBin,
      ['--source', pasPath,
       '--unit-path', unitComp,
       '--unit-path', unitStd,
       '--output', exePath],
      tmpDir,
      'BLAISE_RTL_SRC=' + unitComp,
      outText);
    if (rc <> 0) or (not IsExecutableFile(exePath)) then
    begin
      EmitLog('    smoke compile failed: ' + FirstLines(outText, 3));
      Exit(False);
    end;

    rc := RunCaptureWithEnv(exePath, [], tmpDir, '', outText);
    if (rc = 0) and (Trim(outText) = '42') then
      Result := True
    else
      EmitLog('    smoke execution returned "' + Trim(outText) + '" (expected "42")');
  finally
    DeleteDirectoryRecursive(tmpDir);
  end;
end;

function TUpdaterPipelineWorker.EnsureTargetRepoSynced(ATarget: TUpdaterTarget;
  AAllowUnpackedLocal: Boolean; out AOutSha: string): Boolean;
var
  view: TComponentRepoConfig;
  ws, branch, targetRef, dirtyOut, shaOut, prefix: string;
  rc: Int32;
begin
  AOutSha := '';
  view := GetTargetRepoView(FConfig, ATarget);
  ws := ExcludeTrailingPathDelimiter(ExpandHomePath(view.WorkspaceDir));
  branch := Trim(view.Branch);
  targetRef := Trim(view.TargetRef);
  prefix := '[' + TargetShortName(ATarget) + ']';

  EmitPhase(upSyncRepo, -1.0);

  if not DirectoryExists(ws + '/.git') then
  begin
    if FLocalOnly then
    begin
      if AAllowUnpackedLocal and FileExists(ws + '/project.xml') then
      begin
        EmitLog('[sync] ' + prefix + ' Local-only mode: using unpacked project directory ' + ws);
        Exit(not IsAbortRequested());
      end;
      EmitLog('ERROR: ' + prefix + ' Workspace is not a Git repository for local-only build: ' + ws);
      Exit(False);
    end;
    if DirectoryExists(ws) and DirectoryHasFiles(ws) then
    begin
      EmitLog('ERROR: ' + prefix + ' Workspace exists and is non-empty without .git: ' + ws);
      EmitLog('Choose an empty directory or remove non-git contents first.');
      Exit(False);
    end;
    ForceDirectories(ws);
    EmitLog('$ git clone --branch ' + branch + ' ' + view.RepoUrl + ' ' + ws);
    rc := RunStreamingCommand('git', ['clone', '--progress', '--branch', branch, view.RepoUrl, ws], '');
    if rc <> 0 then
    begin
      EmitLog('ERROR: ' + prefix + ' git clone exited with code ' + IntToStr(rc));
      Exit(False);
    end;
  end
  else if not FLocalOnly then
  begin
    if RunCaptureCommand('git', ['-C', ws, 'status', '--porcelain'], '', dirtyOut) = 0 then
    begin
      if Trim(dirtyOut) <> '' then
        EmitLog('NOTE: ' + prefix + ' Local changes present in workspace.');
    end;

    EmitLog('$ git -C ' + ws + ' fetch --tags --prune origin');
    rc := RunStreamingCommand('git', ['-C', ws, 'fetch', '--tags', '--prune', 'origin'], ws);
    if rc <> 0 then
    begin
      EmitLog('ERROR: ' + prefix + ' git fetch exited with code ' + IntToStr(rc));
      Exit(False);
    end;

    if (targetRef = '') or SameText(targetRef, 'HEAD') then
    begin
      EmitLog('$ git -C ' + ws + ' checkout -B ' + branch + ' origin/' + branch);
      rc := RunStreamingCommand('git', ['-C', ws, 'checkout', '-B', branch, 'origin/' + branch], ws);
    end
    else
    begin
      EmitLog('$ git -C ' + ws + ' checkout ' + targetRef);
      rc := RunStreamingCommand('git', ['-C', ws, 'checkout', targetRef], ws);
    end;
    if rc <> 0 then
    begin
      EmitLog('ERROR: ' + prefix + ' git checkout exited with code ' + IntToStr(rc));
      Exit(False);
    end;
  end
  else
    EmitLog('[sync] ' + prefix + ' Local-only mode: keeping checkout in ' + ws);

  if RunCaptureCommand('git', ['-C', ws, 'rev-parse', '--verify', 'HEAD^{commit}'], '', shaOut) = 0 then
    AOutSha := Trim(shaOut);

  Result := not IsAbortRequested();
end;

function TUpdaterPipelineWorker.EnsureRepoSynced(): Boolean;
begin
  EmitProgress(0.05);
  Result := EnsureTargetRepoSynced(utBlaise, False, FTargetSha);
  if Result then
    EmitProgress(0.15);
end;

function TUpdaterPipelineWorker.EnsureSeedRelease(out ASeedTag: string): Boolean;
var
  ws, seedDir, seedBin, apiUrl, jsonOut, tarUrl, tarTmp: string;
  relInfo: TRemoteReleaseInfo;
  st: TLocalBlaiseStatus;
  rc: Int32;
begin
  Result := False;
  ASeedTag := Trim(FConfig.SeedReleaseTag);
  ws := ExcludeTrailingPathDelimiter(ExpandHomePath(FConfig.WorkspaceDir));
  st := InspectLocalStatus(FConfig);

  EmitPhase(upDownloadSeed, 0.16);

  if (ASeedTag = '') or SameText(ASeedTag, 'auto') then
  begin
    if FLocalOnly then
    begin
      ASeedTag := st.LatestLocalReleaseTag;
      if ASeedTag = '' then
        ASeedTag := st.LatestPreTag;
    end
    else
    begin
      apiUrl := DeriveGitHubApiLatestReleaseUrl(FConfig.RepoUrl);
      EmitLog('$ curl -fsSL ' + apiUrl);
      rc := RunCaptureCommand('curl', ['-fsSL', '-m', '15',
        '-H', 'Accept: application/vnd.github+json',
        '-H', 'User-Agent: kirana-blaise-updater',
        apiUrl], '', jsonOut);
      if rc = 0 then
      begin
        relInfo := ParseGitHubReleaseJson(jsonOut, DetectHostPlatformSuffix());
        if relInfo.Valid then
        begin
          ASeedTag := relInfo.TagName;
          tarUrl := relInfo.TarballUrl;
          EmitLog('[seed] Latest official release is ' + ASeedTag);
        end
        else
          EmitLog('[seed] Release metadata note: ' + relInfo.ErrorMessage);
      end;

      if ASeedTag = '' then
        ASeedTag := st.LatestLocalReleaseTag;
    end;
  end;

  if ASeedTag = '' then
  begin
    EmitLog('ERROR: No release seed tag resolved (neither remote nor cached under releases/).');
    Exit(False);
  end;

  seedDir := ws + '/releases/' + ASeedTag;
  seedBin := seedDir + '/blaise';

  if IsExecutableFile(seedBin) then
  begin
    EmitLog('[seed] Reusing existing release binary: ' + seedBin);
    EmitProgress(0.25);
    Exit(True);
  end;

  if FLocalOnly then
  begin
    EmitLog('ERROR: Seed binary missing for local-only mode: ' + seedBin);
    Exit(False);
  end;

  if tarUrl = '' then
    tarUrl := 'https://github.com/graemeg/blaise/releases/download/' + ASeedTag + '/' +
      ExpectedReleaseTarballName(ASeedTag, DetectHostPlatformSuffix());

  ForceDirectories(seedDir);
  tarTmp := IncludeTrailingPathDelimiter(GetTempDir()) + 'blaise-' + ASeedTag + '-' + IntToStr(GetCurrentPid()) + '.tar.gz';
  try
    EmitLog('$ curl -fL -o ' + tarTmp + ' ' + tarUrl);
    rc := RunStreamingCommand('curl', ['-fL', '--retry', '2', '-o', tarTmp, tarUrl], ws);
    if rc <> 0 then
    begin
      EmitLog('ERROR: Failed to download release tarball (exit ' + IntToStr(rc) + ').');
      Exit(False);
    end;

    EmitProgress(0.22);
    EmitLog('$ tar xzf ' + tarTmp + ' -C ' + seedDir + ' --strip-components=1');
    rc := RunStreamingCommand('tar', ['xzf', tarTmp, '-C', seedDir, '--strip-components=1'], ws);
    if rc <> 0 then
    begin
      EmitLog('ERROR: Failed to extract release tarball (exit ' + IntToStr(rc) + ').');
      Exit(False);
    end;
  finally
    if FileExists(tarTmp) then
      DeleteFile(tarTmp);
  end;

  if not IsExecutableFile(seedBin) then
  begin
    EmitLog('ERROR: Extracted archive did not contain executable blaise at ' + seedBin);
    Exit(False);
  end;

  EmitProgress(0.25);
  Result := not IsAbortRequested();
end;

function TUpdaterPipelineWorker.TryDirectOneStepBuild(const ASeedTag: string): Boolean;
var
  ws, preDirName, preDir, preBin, verStr, errSummary, cand: string;
  st: TLocalBlaiseStatus;
  candidates: TList<string>;
  i: Int32;
begin
  Result := False;
  if not FConfig.FastDirectFirst then Exit(False);

  ws := ExcludeTrailingPathDelimiter(ExpandHomePath(FConfig.WorkspaceDir));
  st := InspectLocalStatus(FConfig);

  verStr := ReadCompilerVersionFromSource(ws);
  preDirName := ComputePreReleaseDirName(verStr);
  preDir := ws + '/releases/' + preDirName;
  preBin := preDir + '/blaise';

  EmitPhase(upDirectTry, 0.28);

  candidates := TList<string>.Create();
  if (st.LatestPreTag <> '') and IsExecutableFile(ws + '/releases/' + st.LatestPreTag + '/blaise') then
    candidates.Add(ws + '/releases/' + st.LatestPreTag + '/blaise');
  if (st.CompilerTargetBinary <> '') and (candidates.IndexOf(st.CompilerTargetBinary) < 0) then
    candidates.Add(st.CompilerTargetBinary);
  if (ASeedTag <> '') and IsExecutableFile(ws + '/releases/' + ASeedTag + '/blaise') then
  begin
    cand := ws + '/releases/' + ASeedTag + '/blaise';
    if candidates.IndexOf(cand) < 0 then
      candidates.Add(cand);
  end;

  for i := 0 to candidates.Count - 1 do
  begin
    if IsAbortRequested() then Exit(False);
    cand := candidates[i];
    EmitLog('[direct] Trying 1-step compile with: ' + cand);
    ForceDirectories(preDir);
    if CompileCompilerBinary(cand, ws, preBin + '.direct', errSummary) and
       RunSmokeProbe(preBin + '.direct', ws) then
    begin
      if FileExists(preBin) then
        DeleteFile(preBin);
      RenameFile(preBin + '.direct', preBin);
      SetPermissions(preBin, $1ED);
      FRollingPreBin := preBin;
      FRollingVersion := preDirName;
      EmitLog('[direct] 1-step direct build + smoke test succeeded; skipping commit replay.');
      EmitProgress(0.75);
      Exit(True);
    end;

    if FileExists(preBin + '.direct') then
      DeleteFile(preBin + '.direct');
    EmitLog('[direct] Candidate could not directly build target commit: ' + errSummary);
  end;

  EmitLog('[direct] Falling back to pure-Pascal rolling bootstrap chain...');
end;

function TUpdaterPipelineWorker.RunPascalRollingBootstrap(const ASeedTag: string): Boolean;
var
  ws, toSha, startSha, startLabel, startBin, curBin, wt, errSummary: string;
  revOut, subjOut, sha, shortSha, preDirName, preDir, preBin, verStr: string;
  rawCommits, commits: TList<string>;
  st: TLocalBlaiseStatus;
  i, rc: Int32;
  frac: Float64;
begin
  Result := False;
  ws := ExcludeTrailingPathDelimiter(ExpandHomePath(FConfig.WorkspaceDir));
  st := InspectLocalStatus(FConfig);

  EmitPhase(upRollingBootstrap, 0.30);

  toSha := FTargetSha;
  if toSha = '' then
  begin
    if RunCaptureCommand('git', ['-C', ws, 'rev-parse', '--verify', 'HEAD^{commit}'], '', revOut) <> 0 then
    begin
      EmitLog('ERROR: Failed to resolve target git commit SHA.');
      Exit(False);
    end;
    toSha := Trim(revOut);
  end;

  // Prefer starting incrementally from LastBuiltSha when valid & ancestor of toSha
  startSha := '';
  startBin := '';
  startLabel := '';
  if (FConfig.LastBuiltSha <> '') and
     (st.LatestPreTag <> '') and
     IsExecutableFile(ws + '/releases/' + st.LatestPreTag + '/blaise') and
     (RunCaptureCommand('git', ['-C', ws, 'merge-base', '--is-ancestor', FConfig.LastBuiltSha, toSha], '', revOut) = 0) then
  begin
    startSha := FConfig.LastBuiltSha;
    startBin := ws + '/releases/' + st.LatestPreTag + '/blaise';
    startLabel := st.LatestPreTag + ' (' + Copy(startSha, 0, 8) + ')';
  end
  else
  begin
    if RunCaptureCommand('git', ['-C', ws, 'rev-parse', '--verify', ASeedTag + '^{commit}'], '', revOut) <> 0 then
    begin
      EmitLog('ERROR: Cannot resolve git commit for seed tag ' + ASeedTag);
      Exit(False);
    end;
    startSha := Trim(revOut);
    startBin := ws + '/releases/' + ASeedTag + '/blaise';
    startLabel := ASeedTag;
    if RunCaptureCommand('git', ['-C', ws, 'merge-base', '--is-ancestor', startSha, toSha], '', revOut) <> 0 then
    begin
      EmitLog('ERROR: Seed tag ' + ASeedTag + ' is not an ancestor of target commit.');
      Exit(False);
    end;
  end;

  if not IsExecutableFile(startBin) then
  begin
    EmitLog('ERROR: Start compiler binary missing: ' + startBin);
    Exit(False);
  end;

  verStr := ReadCompilerVersionFromSource(ws);
  preDirName := ComputePreReleaseDirName(verStr);
  preDir := ws + '/releases/' + preDirName;
  preBin := preDir + '/blaise';
  ForceDirectories(preDir);

  rc := RunCaptureCommand('git', ['-C', ws, 'rev-list', '--reverse', '--first-parent', startSha + '..' + toSha], '', revOut);
  if rc <> 0 then
  begin
    EmitLog('ERROR: git rev-list failed with code ' + IntToStr(rc));
    Exit(False);
  end;

  rawCommits := SplitLines(Trim(revOut));
  commits := TList<string>.Create();
  for i := 0 to rawCommits.Count - 1 do
    if Trim(rawCommits[i]) <> '' then
      commits.Add(Trim(rawCommits[i]));

  EmitLog('[rolling] Starting from ' + startLabel + ' -> ' + Copy(toSha, 0, 8) +
    ' (' + IntToStr(commits.Count) + ' commit(s) to replay)');

  if commits.Count = 0 then
  begin
    CopyBinaryWithMode(startBin, preBin, not SameText(startBin, preBin));
    FRollingPreBin := preBin;
    FRollingVersion := preDirName;
    EmitProgress(0.75);
    Exit(True);
  end;

  wt := IncludeTrailingPathDelimiter(GetTempDir()) + Format('blaise_rollboot_%d_%d', [GetCurrentPid(), Random(100000)]);
  try
    rc := RunCaptureCommand('git', ['-C', ws, 'worktree', 'add', '--detach', wt, startSha], '', revOut);
    if rc <> 0 then
    begin
      EmitLog('ERROR: Failed to create git worktree: ' + Trim(revOut));
      Exit(False);
    end;

    curBin := startBin;
    for i := 0 to commits.Count - 1 do
    begin
      if IsAbortRequested() then Exit(False);

      sha := commits[i];
      shortSha := Copy(sha, 0, 8);
      subjOut := '';
      if RunCaptureCommand('git', ['-C', wt, 'log', '-1', '--format=%s', sha], '', revOut) = 0 then
        subjOut := Trim(revOut);

      EmitLog(Format('[%d/%d] %s  %s', [i + 1, commits.Count, shortSha, subjOut]));

      if RunCaptureCommand('git', ['-C', wt, 'checkout', '--quiet', '--detach', sha], '', revOut) <> 0 then
      begin
        EmitLog('ERROR: Worktree checkout failed at ' + shortSha + ': ' + Trim(revOut));
        Exit(False);
      end;

      if not CompileCompilerBinary(curBin, wt, wt + '/_boot/blaise', errSummary) then
      begin
        EmitLog('BOOTSTRAP_BROKEN at ' + shortSha + ' (' + subjOut + ')');
        EmitLog(errSummary);
        Exit(False);
      end;

      if not RunSmokeProbe(wt + '/_boot/blaise', wt) then
      begin
        EmitLog('SMOKE_FAILED at ' + shortSha + ' (' + subjOut + ')');
        Exit(False);
      end;

      ForceDirectories(wt + '/_carry');
      CopyBinaryWithMode(wt + '/_boot/blaise', wt + '/_carry/blaise', True);
      curBin := wt + '/_carry/blaise';

      frac := Float64(i + 1) / Float64(commits.Count);
      EmitProgress(0.30 + (frac * 0.45));
    end;

    CopyBinaryWithMode(curBin, preBin, True);
    FRollingPreBin := preBin;
    FRollingVersion := preDirName;
    EmitLog('[rolling] Installed ' + preBin + ' [version ' + verStr + ']');
    EmitProgress(0.75);
    Result := not IsAbortRequested();
  finally
    RunCaptureCommand('git', ['-C', ws, 'worktree', 'remove', '--force', wt], '', revOut);
    DeleteDirectoryRecursive(wt);
  end;
end;

function TUpdaterPipelineWorker.BuildCompilerStage(): Boolean;
var
  ws, pasbuildExe, outBin, errSummary: string;
  rc: Int32;
begin
  Result := False;
  ws := ExcludeTrailingPathDelimiter(ExpandHomePath(FConfig.WorkspaceDir));
  outBin := ws + '/compiler/target/blaise';
  ForceDirectories(ws + '/compiler/target');

  EmitPhase(upStageCompiler, 0.76);
  pasbuildExe := FindPasbuildExecutable();

  if FConfig.PasbuildBuildCompiler and (pasbuildExe <> '') then
  begin
    EmitLog('$ ' + pasbuildExe + ' compile -m blaise-compiler --compiler ' + FRollingPreBin);
    rc := RunStreamingCommand(pasbuildExe, ['compile', '-m', 'blaise-compiler', '--compiler', FRollingPreBin],
      ws, 'BLAISE_RTL_SRC=' + ws + '/compiler/src/main/pascal');
    if rc <> 0 then
    begin
      EmitLog('ERROR: PasBuild compiler stage exited with code ' + IntToStr(rc));
      Exit(False);
    end;
  end
  else
  begin
    EmitLog('$ ' + FRollingPreBin + ' --source compiler/src/main/pascal/Blaise.pas --output ' + outBin);
    if not CompileCompilerBinary(FRollingPreBin, ws, outBin, errSummary) then
    begin
      EmitLog('ERROR: Compiler stage failed: ' + errSummary);
      Exit(False);
    end;
  end;

  EmitProgress(0.85);
  Result := not IsAbortRequested();
end;

function TUpdaterPipelineWorker.RunPascalFixpointCheck(): Boolean;
var
  ws, targetBin, workDir, stage2Dir, stage3Dir, stage2Bin, stage3Bin, errSummary, outText: string;
  byteSize: Int64;
  rc: Int32;
begin
  if not FConfig.VerifyFixpoint then
  begin
    EmitProgress(0.95);
    Exit(True);
  end;

  ws := ExcludeTrailingPathDelimiter(ExpandHomePath(FConfig.WorkspaceDir));
  targetBin := ws + '/compiler/target/blaise';
  if not IsExecutableFile(targetBin) then
    targetBin := FRollingPreBin;

  EmitPhase(upFixpointCheck, 0.86);

  workDir := IncludeTrailingPathDelimiter(GetTempDir()) + Format('fpbin_%d_%d', [GetCurrentPid(), Random(100000)]);
  stage2Dir := workDir + '/stage2';
  stage3Dir := workDir + '/stage3';
  stage2Bin := stage2Dir + '/blaise';
  stage3Bin := stage3Dir + '/blaise';

  try
    ForceDirectories(stage2Dir);
    ForceDirectories(stage3Dir);

    EmitLog('[fixpoint 1/3] stage-1 -> stage-2 binary...');
    if not CompileCompilerBinary(targetBin, ws, stage2Bin, errSummary) then
    begin
      EmitLog('STAGE2_BUILD_FAIL: ' + errSummary);
      Exit(False);
    end;

    rc := RunCaptureCommand(stage2Bin, ['--help'], workDir, outText);
    if rc <> 0 then
    begin
      EmitLog('STAGE2_NOT_RUNNABLE (exit ' + IntToStr(rc) + ')');
      Exit(False);
    end;

    EmitProgress(0.91);
    EmitLog('[fixpoint 2/3] stage-2 -> stage-3 binary (self-host verification)...');
    if not CompileCompilerBinary(stage2Bin, ws, stage3Bin, errSummary) then
    begin
      EmitLog('STAGE3_BUILD_FAIL: ' + errSummary);
      Exit(False);
    end;

    EmitLog('[fixpoint 3/3] Comparing stage-2 vs stage-3 bytes...');
    if not CompareFilesByteIdentical(stage2Bin, stage3Bin, byteSize) then
    begin
      EmitLog('BINARY_FIXPOINT_MISMATCH: stage-2 and stage-3 binaries differ');
      Exit(False);
    end;

    EmitLog('BINARY_FIXPOINT_OK (' + IntToStr(byteSize) + ' bytes identical)');
    EmitProgress(0.95);
    Result := not IsAbortRequested();
  finally
    DeleteDirectoryRecursive(workDir);
  end;
end;

function TUpdaterPipelineWorker.InstallBinariesAndCfg(const ASeedTag: string): Boolean;
var
  ws, preDir, cfgPath, seedDir, installDir: string;
begin
  Result := False;
  ws := ExcludeTrailingPathDelimiter(ExpandHomePath(FConfig.WorkspaceDir));
  if FRollingPreBin = '' then
  begin
    EmitLog('ERROR: Missing built compiler binary path.');
    Exit(False);
  end;

  EmitPhase(upInstallSymlinks, 0.96);
  preDir := ExtractFileDir(FRollingPreBin);
  seedDir := ws + '/releases/' + ASeedTag;

  if IsExecutableFile(ws + '/compiler/target/blaise') and
     (not SameText(ws + '/compiler/target/blaise', FRollingPreBin)) then
  begin
    CopyBinaryWithMode(ws + '/compiler/target/blaise', preDir + '/blaise.new', True);
    if FileExists(preDir + '/blaise.new') then
    begin
      DeleteFile(FRollingPreBin);
      RenameFile(preDir + '/blaise.new', FRollingPreBin);
      SetPermissions(FRollingPreBin, $1ED);
      EmitLog('[install] Updated ' + FRollingPreBin + ' from compiled stage binary.');
    end;
  end;

  cfgPath := preDir + '/blaise.cfg';
  FtWriteTextFile(cfgPath, BuildSelfContainedCfgContent());
  EmitLog('[install] Wrote ' + cfgPath);

  CopyBinaryWithMode(seedDir + '/pdr', preDir + '/pdr', False);
  CopyBinaryWithMode(seedDir + '/pdr-dap', preDir + '/pdr-dap', False);

  if FConfig.InstallSymlinks then
  begin
    installDir := ExcludeTrailingPathDelimiter(ExpandHomePath(FConfig.BinInstallDir));
    ForceDirectories(installDir);
    EnsureSymlink(FRollingPreBin, installDir + '/blaise');
    EmitLog('[install] Symlinked ' + installDir + '/blaise -> ' + FRollingPreBin);
    if FileExists(preDir + '/pdr') then
    begin
      EnsureSymlink(preDir + '/pdr', installDir + '/pdr');
      EmitLog('[install] Symlinked ' + installDir + '/pdr');
    end;
    if FileExists(preDir + '/pdr-dap') then
    begin
      EnsureSymlink(preDir + '/pdr-dap', installDir + '/pdr-dap');
      EmitLog('[install] Symlinked ' + installDir + '/pdr-dap');
    end;
  end;

  if FTargetSha <> '' then
    EmitBuiltCommit(FTargetSha);

  EmitProgress(1.0);
  Result := True;
end;

function TUpdaterPipelineWorker.ResolveActiveCompiler(): string;
var
  binDir, candidate: string;
begin
  binDir := ExcludeTrailingPathDelimiter(ExpandHomePath(FConfig.BinInstallDir));
  if FConfig.BlaiseEnabled and FConfig.InstallSymlinks and (binDir <> '') then
  begin
    candidate := binDir + '/blaise';
    if IsExecutableFile(candidate) then
      Exit(candidate);
  end;
  if IsExecutableFile(FRollingPreBin) then
    Exit(FRollingPreBin);
  Result := FindActiveBlaiseBinary(FConfig);
end;

function TUpdaterPipelineWorker.RunPasbuildGoalForTarget(ATarget: TUpdaterTarget;
  const AGoal, ACompilerBin: string; ANoIncremental: Boolean): Boolean;
var
  pasbuildExe, ws, prefix: string;
  rc: Int32;
begin
  prefix := '[' + TargetShortName(ATarget) + ']';
  pasbuildExe := FindPasbuildExecutable();
  if pasbuildExe = '' then
  begin
    EmitLog('ERROR: ' + prefix + ' pasbuild executable not found in PATH or ~/blaise/pasbuild.');
    Exit(False);
  end;
  if not IsExecutableFile(ACompilerBin) then
  begin
    EmitLog('ERROR: ' + prefix + ' Blaise compiler executable not found.');
    Exit(False);
  end;

  ws := ExcludeTrailingPathDelimiter(ExpandHomePath(GetTargetRepoView(FConfig, ATarget).WorkspaceDir));
  if not FileExists(ws + '/project.xml') then
  begin
    EmitLog('ERROR: ' + prefix + ' Missing project.xml in ' + ws);
    Exit(False);
  end;

  if ANoIncremental then
  begin
    EmitLog('$ ' + pasbuildExe + ' ' + AGoal + ' --compiler ' + ACompilerBin + ' --no-incremental');
    rc := RunStreamingCommand(pasbuildExe, [AGoal, '--compiler', ACompilerBin, '--no-incremental'], ws);
  end
  else
  begin
    EmitLog('$ ' + pasbuildExe + ' ' + AGoal + ' --compiler ' + ACompilerBin);
    rc := RunStreamingCommand(pasbuildExe, [AGoal, '--compiler', ACompilerBin], ws);
  end;

  if rc <> 0 then
  begin
    EmitLog('ERROR: ' + prefix + ' pasbuild ' + AGoal + ' exited with code ' + IntToStr(rc));
    Exit(False);
  end;
  Result := not IsAbortRequested();
end;

function TUpdaterPipelineWorker.RunBlaiseUIPipeline(): Boolean;
var
  compilerBin: string;
begin
  Result := False;
  EmitLog('--- Target: BlaiseUI ---');
  if not EnsureTargetRepoSynced(utBlaiseUI, True, FBlaiseUISha) then
    Exit(False);

  compilerBin := ResolveActiveCompiler();
  EmitPhase(upBuildBlaiseUI, -1.0);
  if not RunPasbuildGoalForTarget(utBlaiseUI, 'install', compilerBin, FConfig.BlaiseUI.NoIncremental) then
    Exit(False);

  if FConfig.BlaiseUI.RunTests then
  begin
    EmitPhase(upTestBlaiseUI, -1.0);
    if not RunPasbuildGoalForTarget(utBlaiseUI, 'test', compilerBin, FConfig.BlaiseUI.NoIncremental) then
      Exit(False);
  end;

  if FBlaiseUISha <> '' then
    EmitBuiltCommit(FBlaiseUISha, utBlaiseUI);

  EmitLog('[BlaiseUI] Packages installed cleanly via pasbuild install.');
  Result := True;
end;

function TUpdaterPipelineWorker.RunHexagramPipeline(): Boolean;
var
  compilerBin, ws, installDir, appBin, cliBin: string;
begin
  Result := False;
  EmitLog('--- Target: Hexagram IDE ---');
  if not EnsureTargetRepoSynced(utHexagram, True, FHexagramSha) then
    Exit(False);

  if (FindInstalledPasbuildPackageDir('bui-widgets', '') = '') and
     (FindInstalledPasbuildPackageDir('bui-core', '') = '') then
  begin
    EmitLog('ERROR: [Hexagram] BlaiseUI packages are not installed in ~/.pasbuild/repository.');
    EmitLog('Enable BlaiseUI target or install BlaiseUI before building Hexagram.');
    Exit(False);
  end;

  compilerBin := ResolveActiveCompiler();
  EmitPhase(upBuildHexagram, -1.0);
  if not RunPasbuildGoalForTarget(utHexagram, 'compile', compilerBin, FConfig.Hexagram.NoIncremental) then
    Exit(False);

  if FConfig.Hexagram.RunTests then
  begin
    EmitPhase(upTestHexagram, -1.0);
    if not RunPasbuildGoalForTarget(utHexagram, 'test', compilerBin, FConfig.Hexagram.NoIncremental) then
      Exit(False);
  end;

  ws := ExcludeTrailingPathDelimiter(ExpandHomePath(FConfig.Hexagram.WorkspaceDir));
  appBin := ws + '/app/target/hexagram';
  cliBin := ws + '/cli/target/hexagram-cli';

  if FConfig.Hexagram.InstallSymlinks then
  begin
    EmitPhase(upInstallHexagram, -1.0);
    installDir := ExcludeTrailingPathDelimiter(ExpandHomePath(FConfig.BinInstallDir));
    ForceDirectories(installDir);
    if IsExecutableFile(appBin) then
    begin
      EnsureSymlink(appBin, installDir + '/hexagram');
      EmitLog('[install] Symlinked ' + installDir + '/hexagram -> ' + appBin);
    end
    else
      EmitLog('WARNING: [Hexagram] Built binary not found at ' + appBin);

    if IsExecutableFile(cliBin) then
    begin
      EnsureSymlink(cliBin, installDir + '/hexagram-cli');
      EmitLog('[install] Symlinked ' + installDir + '/hexagram-cli -> ' + cliBin);
    end;
  end;

  if FHexagramSha <> '' then
    EmitBuiltCommit(FHexagramSha, utHexagram);

  EmitLog('[Hexagram] Build completed cleanly.');
  Result := True;
end;

procedure TUpdaterPipelineWorker.RunDryRunPipeline();
var
  ev: TUpdaterEvent;
begin
  if FConfig.BlaiseEnabled then
  begin
    EmitPhase(upSyncRepo, 0.10);
    EmitLog('[dry-run] [Blaise] Would sync ' + FConfig.RepoUrl + ' (' + FConfig.Branch + ') into ' + FConfig.WorkspaceDir);
    FtSleep(25);
    if IsAbortRequested() then
    begin
      ClearUpdaterEvent(ev);
      ev.Kind := uePipelineDone;
      ev.Phase := upAborted;
      ev.Success := False;
      PushEvent(ev);
      Exit;
    end;

    EmitPhase(upDownloadSeed, 0.20);
    EmitLog('[dry-run] [Blaise] Would ensure release seed tag: ' + FConfig.SeedReleaseTag);
    FtSleep(25);

    if FConfig.FastDirectFirst then
    begin
      EmitPhase(upDirectTry, 0.30);
      EmitLog('[dry-run] [Blaise] Would try 1-step direct build + smoke test before rolling fallback');
    end
    else
    begin
      EmitPhase(upRollingBootstrap, 0.35);
      EmitLog('[dry-run] [1/2] abc1234  simulated pure-Pascal rolling step');
      EmitLog('[dry-run] [2/2] def5678  simulated final commit step');
    end;
    FtSleep(25);

    EmitPhase(upStageCompiler, 0.45);
    EmitLog('[dry-run] [Blaise] Would build compiler target binary via pasbuild');
    if FConfig.VerifyFixpoint then
    begin
      EmitPhase(upFixpointCheck, 0.52);
      EmitLog('[dry-run] [Blaise] Would verify stage-2 == stage-3 BINARY_FIXPOINT_OK in Pascal');
    end;
    EmitPhase(upInstallSymlinks, 0.58);
    EmitLog('[dry-run] [Blaise] Would write blaise.cfg and symlink into ' + FConfig.BinInstallDir);
  end;

  if FConfig.BlaiseUI.Enabled and (not IsAbortRequested()) then
  begin
    EmitPhase(upBuildBlaiseUI, 0.68);
    EmitLog('[dry-run] [BlaiseUI] Would sync ' + FConfig.BlaiseUI.RepoUrl + ' (' + FConfig.BlaiseUI.Branch + ') into ' + FConfig.BlaiseUI.WorkspaceDir);
    EmitLog('[dry-run] [BlaiseUI] Would run pasbuild install --compiler blaise');
    if FConfig.BlaiseUI.RunTests then
    begin
      EmitPhase(upTestBlaiseUI, 0.74);
      EmitLog('[dry-run] [BlaiseUI] Would run pasbuild test --compiler blaise');
    end;
    FtSleep(25);
  end;

  if FConfig.Hexagram.Enabled and (not IsAbortRequested()) then
  begin
    EmitPhase(upBuildHexagram, 0.84);
    EmitLog('[dry-run] [Hexagram] Would sync ' + FConfig.Hexagram.RepoUrl + ' (' + FConfig.Hexagram.Branch + ') into ' + FConfig.Hexagram.WorkspaceDir);
    EmitLog('[dry-run] [Hexagram] Would run pasbuild compile --compiler blaise');
    if FConfig.Hexagram.RunTests then
    begin
      EmitPhase(upTestHexagram, 0.90);
      EmitLog('[dry-run] [Hexagram] Would run pasbuild test --compiler blaise');
    end;
    if FConfig.Hexagram.InstallSymlinks then
    begin
      EmitPhase(upInstallHexagram, 0.96);
      EmitLog('[dry-run] [Hexagram] Would symlink hexagram and hexagram-cli into ' + FConfig.BinInstallDir);
    end;
    FtSleep(25);
  end;

  EmitProgress(1.0);
  ClearUpdaterEvent(ev);
  ev.Kind := uePipelineDone;
  if IsAbortRequested() then
  begin
    ev.Phase := upAborted;
    ev.Success := False;
  end
  else
  begin
    ev.Phase := upCompleted;
    ev.Success := True;
  end;
  ev.AllStatus := InspectAllTargetsStatus(FConfig);
  ev.Status := ev.AllStatus.Items[Ord(utBlaise)];
  PushEvent(ev);
end;

procedure TUpdaterPipelineWorker.Execute();
var
  seedTag: string;
  bootOk, ok: Boolean;
  ev: TUpdaterEvent;
  finalPhase: TUpdaterPhase;
begin
  if FConfig.DryRun then
  begin
    RunDryRunPipeline();
    Exit;
  end;

  ok := True;
  seedTag := '';
  finalPhase := upFailed;

  if FConfig.BlaiseEnabled then
  begin
    ok := False;
    EmitLog('--- Target: Blaise Compiler ---');
    if EnsureRepoSynced() and EnsureSeedRelease(seedTag) then
    begin
      bootOk := TryDirectOneStepBuild(seedTag);
      if (not bootOk) and (not IsAbortRequested()) then
        bootOk := RunPascalRollingBootstrap(seedTag);

      if bootOk and
         BuildCompilerStage() and
         RunPascalFixpointCheck() and
         InstallBinariesAndCfg(seedTag) then
        ok := True;
    end;
  end;

  if ok and FConfig.BlaiseUI.Enabled and (not IsAbortRequested()) then
  begin
    EmitProgress(0.60);
    ok := RunBlaiseUIPipeline();
    if ok then
      EmitProgress(0.78);
  end;

  if ok and FConfig.Hexagram.Enabled and (not IsAbortRequested()) then
  begin
    EmitProgress(0.80);
    ok := RunHexagramPipeline();
  end;

  if IsAbortRequested() then
  begin
    ok := False;
    finalPhase := upAborted;
  end
  else if ok then
  begin
    EmitProgress(1.0);
    finalPhase := upCompleted;
  end;

  ClearUpdaterEvent(ev);
  ev.Kind := uePipelineDone;
  ev.Phase := finalPhase;
  ev.Success := ok;
  ev.AllStatus := InspectAllTargetsStatus(FConfig);
  ev.Status := ev.AllStatus.Items[Ord(utBlaise)];
  PushEvent(ev);
end;

end.
