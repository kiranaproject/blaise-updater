// blaiseupdater.window.pas — FTML-driven GUI window for blaise-updater
// Copyright (c) 2026 Dio Affriza — SPDX-License-Identifier: MPL-2.0

unit BlaiseUpdater.Window;

interface

uses
  Classes, SysUtils, Math, StrUtils, Generics.Collections,
  Floria.Toolkit, Floria.Toolkit.Types, Floria.Toolkit.FTML,
  BlaiseUpdater.Res, BlaiseUpdater.Model, BlaiseUpdater.Worker, BlaiseUpdater.Styles;

type
  TBlaiseUpdaterWindow = class(TFtFTMLForm)
  private
    FConfig        : TUpdaterConfig;
    FConfigIniPath : string;
    FAutoCheck     : Boolean;
    FStatus        : TLocalBlaiseStatus;
    FCurrentPhase  : TUpdaterPhase;
    FActiveWorker  : TUpdaterThreadBase;
    FRunning       : Boolean;
    FLogLines      : TList<string>;

    // UI widgets resolved from FTML
    FLblLocalValue      : TFtLabel;
    FLblActiveValue     : TFtLabel;
    FLblRemoteValue     : TFtLabel;
    FTxtWorkspaceDir    : TFtTextInput;
    FBtnBrowseWorkspace : TFtButton;
    FTxtRepoUrl         : TFtTextInput;
    FTxtBranch          : TFtTextInput;
    FTxtTargetRef       : TFtTextInput;
    FTxtSeedTag         : TFtTextInput;
    FTxtBinDir          : TFtTextInput;
    FChkFastDirectFirst : TFtCheckBox;
    FChkVerifyFixpoint  : TFtCheckBox;
    FChkInstallSymlinks : TFtCheckBox;
    FChkPasbuildStage   : TFtCheckBox;
    FLblPhaseStatus     : TFtLabel;
    FLblPercent         : TFtLabel;
    FPbProgress         : TFtProgressBar;
    FTxtLog             : TFtTextArea;
    FBtnCheckUpdates    : TFtButton;
    FBtnTheme           : TFtButton;
    FBtnClearLog        : TFtButton;
    FBtnAbort           : TFtButton;
    FBtnBootstrapLocal  : TFtButton;
    FBtnUpdate          : TFtButton;

    procedure SetupUI();
    procedure PopulateInputsFromConfig();
    procedure PullConfigFromInputs();
    function  JoinLogLines(): string;
    procedure FlushLogView();
    procedure UpdateActionButtonsState();
    procedure UpdateThemeButtonLabel();
    procedure RenderStatusLabels(const AStatus: TLocalBlaiseStatus; ARemoteChecked: Boolean);
    procedure SetPhaseAndProgress(APhase: TUpdaterPhase; AProgress: Float64);
    procedure StopAndFreeWorker();

    procedure HandleAppTimer(Sender: TObject);
    procedure HandleBrowseWorkspaceClick(Sender: TObject);
    procedure HandleCheckUpdatesClick(Sender: TObject);
    procedure HandleThemeToggleClick(Sender: TObject);
    procedure HandleClearLogClick(Sender: TObject);
    procedure HandleAbortClick(Sender: TObject);
    procedure HandleBootstrapLocalClick(Sender: TObject);
    procedure HandleUpdateClick(Sender: TObject);
  protected
    procedure DoMouseDown(AX, AY, AButton: Int32); override;
    function  DoClose(): Boolean; override;
  public
    constructor Create(const ACustomIniPath: string = ''; AAutoCheck: Boolean = True); reintroduce;
    procedure AfterConstruction(); override;
    destructor Destroy(); override;

    procedure AppendLogLine(const ALine: string);
    procedure ClearLog();
    procedure DrainWorkerEvents();
    procedure StartStatusCheck(AFetchRemote: Boolean);
    procedure StartPipeline(ALocalOnly: Boolean);
    procedure SetDryRun(AValue: Boolean);
    procedure SetDarkMode(AValue: Boolean);

    property CurrentPhase: TUpdaterPhase read FCurrentPhase;
    property IsRunning: Boolean read FRunning;
    property Config: TUpdaterConfig read FConfig;
    property LocalStatus: TLocalBlaiseStatus read FStatus;
  end;

implementation

constructor TBlaiseUpdaterWindow.Create(const ACustomIniPath: string; AAutoCheck: Boolean);
begin
  ApplyBlaiseUpdaterStyles();
  inherited Create(900, 700, 'Blaise Updater', 'TBlaiseUpdaterWindow');

  FConfigIniPath := ACustomIniPath;
  FAutoCheck := AAutoCheck;
  FConfig := LoadUpdaterConfig(FConfigIniPath);
  FCurrentPhase := upIdle;
  FActiveWorker := nil;
  FRunning := False;
  FLogLines := TList<string>.Create();
  ClearLocalBlaiseStatus(FStatus);
end;

procedure TBlaiseUpdaterWindow.AfterConstruction();
begin
  inherited AfterConstruction();
  SetupUI();
  PopulateInputsFromConfig();
  UpdateThemeButtonLabel();
  UpdateActionButtonsState();

  FtApp().SetTimer(50, @HandleAppTimer);

  if FAutoCheck then
    StartStatusCheck(False);
end;

destructor TBlaiseUpdaterWindow.Destroy();
begin
  FtApp().ClearTimer();
  StopAndFreeWorker();
  FLogLines := nil;
  inherited Destroy();
end;

procedure TBlaiseUpdaterWindow.DoMouseDown(AX, AY, AButton: Int32);
var
  wx, wy: Int32;
begin
  inherited DoMouseDown(AX, AY, AButton);
  if (AButton = 1) and (AY <= 56) then
  begin
    GetPosition(wx, wy);
    BeginWindowMove(wx + AX, wy + AY);
  end;
end;

function TBlaiseUpdaterWindow.DoClose(): Boolean;
begin
  Result := inherited DoClose();
  if Result then
  begin
    FtApp().ClearTimer();
    StopAndFreeWorker();
  end;
end;

procedure TBlaiseUpdaterWindow.SetupUI();
var
  w: TFtWidget;
begin
  w := FindWidget('lblLocalValue');
  if w is TFtLabel then FLblLocalValue := TFtLabel(w);

  w := FindWidget('lblActiveValue');
  if w is TFtLabel then FLblActiveValue := TFtLabel(w);

  w := FindWidget('lblRemoteValue');
  if w is TFtLabel then FLblRemoteValue := TFtLabel(w);

  w := FindWidget('txtWorkspaceDir');
  if w is TFtTextInput then FTxtWorkspaceDir := TFtTextInput(w);

  w := FindWidget('btnBrowseWorkspace');
  if w is TFtButton then
  begin
    FBtnBrowseWorkspace := TFtButton(w);
    FBtnBrowseWorkspace.OnClick := @HandleBrowseWorkspaceClick;
  end;

  w := FindWidget('txtRepoUrl');
  if w is TFtTextInput then FTxtRepoUrl := TFtTextInput(w);

  w := FindWidget('txtBranch');
  if w is TFtTextInput then FTxtBranch := TFtTextInput(w);

  w := FindWidget('txtTargetRef');
  if w is TFtTextInput then FTxtTargetRef := TFtTextInput(w);

  w := FindWidget('txtSeedTag');
  if w is TFtTextInput then FTxtSeedTag := TFtTextInput(w);

  w := FindWidget('txtBinDir');
  if w is TFtTextInput then FTxtBinDir := TFtTextInput(w);

  w := FindWidget('chkFastDirectFirst');
  if w is TFtCheckBox then FChkFastDirectFirst := TFtCheckBox(w);

  w := FindWidget('chkVerifyFixpoint');
  if w is TFtCheckBox then FChkVerifyFixpoint := TFtCheckBox(w);

  w := FindWidget('chkInstallSymlinks');
  if w is TFtCheckBox then FChkInstallSymlinks := TFtCheckBox(w);

  w := FindWidget('chkPasbuildStage');
  if w is TFtCheckBox then FChkPasbuildStage := TFtCheckBox(w);

  w := FindWidget('lblPhaseStatus');
  if w is TFtLabel then FLblPhaseStatus := TFtLabel(w);

  w := FindWidget('lblPercent');
  if w is TFtLabel then FLblPercent := TFtLabel(w);

  w := FindWidget('pbProgress');
  if w is TFtProgressBar then
  begin
    FPbProgress := TFtProgressBar(w);
    FPbProgress.CornerRadius := 4.0;
    FPbProgress.ShowText := False;
  end;

  w := FindWidget('txtLog');
  if w is TFtTextArea then
  begin
    FTxtLog := TFtTextArea(w);
    FTxtLog.ReadOnly := True;
  end;

  w := FindWidget('btnCheckUpdates');
  if w is TFtButton then
  begin
    FBtnCheckUpdates := TFtButton(w);
    FBtnCheckUpdates.OnClick := @HandleCheckUpdatesClick;
  end;

  w := FindWidget('btnTheme');
  if w is TFtButton then
  begin
    FBtnTheme := TFtButton(w);
    FBtnTheme.OnClick := @HandleThemeToggleClick;
  end;

  w := FindWidget('btnClearLog');
  if w is TFtButton then
  begin
    FBtnClearLog := TFtButton(w);
    FBtnClearLog.OnClick := @HandleClearLogClick;
  end;

  w := FindWidget('btnAbort');
  if w is TFtButton then
  begin
    FBtnAbort := TFtButton(w);
    FBtnAbort.OnClick := @HandleAbortClick;
  end;

  w := FindWidget('btnBootstrapLocal');
  if w is TFtButton then
  begin
    FBtnBootstrapLocal := TFtButton(w);
    FBtnBootstrapLocal.OnClick := @HandleBootstrapLocalClick;
  end;

  w := FindWidget('btnUpdate');
  if w is TFtButton then
  begin
    FBtnUpdate := TFtButton(w);
    FBtnUpdate.OnClick := @HandleUpdateClick;
  end;
end;

procedure TBlaiseUpdaterWindow.PopulateInputsFromConfig();
begin
  if FTxtWorkspaceDir <> nil then FTxtWorkspaceDir.Text := FConfig.WorkspaceDir;
  if FTxtRepoUrl <> nil then FTxtRepoUrl.Text := FConfig.RepoUrl;
  if FTxtBranch <> nil then FTxtBranch.Text := FConfig.Branch;
  if FTxtTargetRef <> nil then FTxtTargetRef.Text := FConfig.TargetRef;
  if FTxtSeedTag <> nil then FTxtSeedTag.Text := FConfig.SeedReleaseTag;
  if FTxtBinDir <> nil then FTxtBinDir.Text := FConfig.BinInstallDir;
  if FChkFastDirectFirst <> nil then FChkFastDirectFirst.Checked := FConfig.FastDirectFirst;
  if FChkVerifyFixpoint <> nil then FChkVerifyFixpoint.Checked := FConfig.VerifyFixpoint;
  if FChkInstallSymlinks <> nil then FChkInstallSymlinks.Checked := FConfig.InstallSymlinks;
  if FChkPasbuildStage <> nil then FChkPasbuildStage.Checked := FConfig.PasbuildBuildCompiler;
end;

procedure TBlaiseUpdaterWindow.PullConfigFromInputs();
begin
  if FTxtWorkspaceDir <> nil then FConfig.WorkspaceDir := ExpandHomePath(FTxtWorkspaceDir.Text);
  if FTxtRepoUrl <> nil then FConfig.RepoUrl := Trim(FTxtRepoUrl.Text);
  if FTxtBranch <> nil then FConfig.Branch := Trim(FTxtBranch.Text);
  if FTxtTargetRef <> nil then FConfig.TargetRef := Trim(FTxtTargetRef.Text);
  if FTxtSeedTag <> nil then FConfig.SeedReleaseTag := Trim(FTxtSeedTag.Text);
  if FTxtBinDir <> nil then FConfig.BinInstallDir := ExpandHomePath(FTxtBinDir.Text);
  if FChkFastDirectFirst <> nil then FConfig.FastDirectFirst := FChkFastDirectFirst.Checked;
  if FChkVerifyFixpoint <> nil then FConfig.VerifyFixpoint := FChkVerifyFixpoint.Checked;
  if FChkInstallSymlinks <> nil then FConfig.InstallSymlinks := FChkInstallSymlinks.Checked;
  if FChkPasbuildStage <> nil then FConfig.PasbuildBuildCompiler := FChkPasbuildStage.Checked;
end;

procedure TBlaiseUpdaterWindow.UpdateActionButtonsState();
begin
  if FBtnCheckUpdates <> nil then FBtnCheckUpdates.Enabled := not FRunning;
  if FBtnBootstrapLocal <> nil then FBtnBootstrapLocal.Enabled := not FRunning;
  if FBtnUpdate <> nil then FBtnUpdate.Enabled := not FRunning;
  if FBtnBrowseWorkspace <> nil then FBtnBrowseWorkspace.Enabled := not FRunning;
  if FBtnAbort <> nil then FBtnAbort.Enabled := FRunning;
end;

procedure TBlaiseUpdaterWindow.UpdateThemeButtonLabel();
begin
  if FBtnTheme <> nil then
  begin
    if FtApp().DarkMode then
      FBtnTheme.Text := 'Light Mode'
    else
      FBtnTheme.Text := 'Dark Mode';
  end;
end;

procedure TBlaiseUpdaterWindow.RenderStatusLabels(const AStatus: TLocalBlaiseStatus; ARemoteChecked: Boolean);
var
  localTxt, activeTxt, remoteTxt: string;
begin
  if FLblLocalValue <> nil then
  begin
    if not AStatus.WorkspaceExists then
      localTxt := 'Not cloned yet (ready to initialize workspace)'
    else if not AStatus.IsGitRepo then
      localTxt := 'Directory exists (no .git repository found)'
    else
    begin
      localTxt := AStatus.CurrentBranch;
      if AStatus.LocalCommitShort <> '' then
        localTxt := localTxt + ' @ ' + AStatus.LocalCommitShort;
      if AStatus.LocalDescribeTag <> '' then
        localTxt := localTxt + ' (' + AStatus.LocalDescribeTag + ')';
      if AStatus.PasbuildPath <> '' then
        localTxt := localTxt + '  |  PasBuild: ready'
      else
        localTxt := localTxt + '  |  PasBuild: missing';
    end;
    FLblLocalValue.Text := localTxt;
  end;

  if FLblActiveValue <> nil then
  begin
    if AStatus.ActiveBinaryPath <> '' then
    begin
      activeTxt := AStatus.ActiveBinaryPath;
      if AStatus.ActiveBinaryVersion <> '' then
        activeTxt := activeTxt + '  [' + AStatus.ActiveBinaryVersion + ']';
    end
    else
      activeTxt := 'None built yet (will download release seed)';
    FLblActiveValue.Text := activeTxt;
  end;

  if FLblRemoteValue <> nil then
  begin
    if not ARemoteChecked then
    begin
      if AStatus.AvailableSeedTags <> '' then
        remoteTxt := 'Cached seeds: ' + AStatus.AvailableSeedTags + '  (click Check Updates to query GitHub)'
      else
        remoteTxt := 'Click Check Updates to query GitHub releases and branch head';
    end
    else
    begin
      remoteTxt := '';
      if AStatus.RemoteLatestTag <> '' then
        remoteTxt := 'Release ' + AStatus.RemoteLatestTag;
      if AStatus.RemoteHeadShort <> '' then
      begin
        if remoteTxt <> '' then remoteTxt := remoteTxt + '  |  ';
        remoteTxt := remoteTxt + FConfig.Branch + ' @ ' + AStatus.RemoteHeadShort;
      end;
      if AStatus.UpdateAvailable then
      begin
        if AStatus.BehindCount > 0 then
          remoteTxt := remoteTxt + '  (' + IntToStr(AStatus.BehindCount) + ' commit(s) behind)'
        else
          remoteTxt := remoteTxt + '  (update available)';
      end
      else if AStatus.RemoteHeadShort <> '' then
        remoteTxt := remoteTxt + '  (up to date)';

      if remoteTxt = '' then
        remoteTxt := 'GitHub unreachable (offline mode available)';
    end;
    FLblRemoteValue.Text := remoteTxt;
  end;
end;

procedure TBlaiseUpdaterWindow.SetPhaseAndProgress(APhase: TUpdaterPhase; AProgress: Float64);
var
  clamped: Float64;
begin
  FCurrentPhase := APhase;
  if FLblPhaseStatus <> nil then
    FLblPhaseStatus.Text := PhaseToLabel(APhase);

  if (AProgress >= 0.0) and (FPbProgress <> nil) then
  begin
    clamped := Max(0.0, Min(1.0, AProgress));
    FPbProgress.Value := clamped;
    if FLblPercent <> nil then
      FLblPercent.Text := IntToStr(Round(clamped * 100.0)) + '%';
  end;
end;

function TBlaiseUpdaterWindow.JoinLogLines(): string;
var
  sb: TStringBuilder;
  i: Int32;
begin
  if (FLogLines = nil) or (FLogLines.Count = 0) then Exit('');
  sb := TStringBuilder.Create();
  for i := 0 to FLogLines.Count - 1 do
  begin
    if i > 0 then
      sb.Append(LineEnding);
    sb.Append(FLogLines[i]);
  end;
  Result := sb.ToString();
end;

procedure TBlaiseUpdaterWindow.FlushLogView();
begin
  if (FLogLines = nil) or (FTxtLog = nil) then Exit;
  FTxtLog.Text := JoinLogLines();
  if FTxtLog.ContentHeight > FTxtLog.Height then
    FTxtLog.SetScrollPos(0.0, FTxtLog.ContentHeight - FTxtLog.Height);
  Invalidate();
end;

procedure TBlaiseUpdaterWindow.AppendLogLine(const ALine: string);
begin
  if FLogLines = nil then Exit;
  FLogLines.Add(ALine);
  while FLogLines.Count > 2000 do
    FLogLines.Delete(0);
  FlushLogView();
end;

procedure TBlaiseUpdaterWindow.ClearLog();
begin
  if FLogLines <> nil then
    FLogLines.Clear();
  if FTxtLog <> nil then
    FTxtLog.Text := '';
  Invalidate();
end;

procedure TBlaiseUpdaterWindow.StopAndFreeWorker();
begin
  if FActiveWorker <> nil then
  begin
    FActiveWorker.RequestAbort();
    FActiveWorker.WaitFor();
    FActiveWorker := nil;
  end;
  FRunning := False;
end;

procedure TBlaiseUpdaterWindow.DrainWorkerEvents();
var
  events: TUpdaterEventArray;
  i: Int32;
  logDirty: Boolean;
  doneProgress: Float64;
begin
  if FActiveWorker = nil then Exit;

  events := FActiveWorker.DrainEvents();
  if Length(events) = 0 then
  begin
    if (not FRunning) and FActiveWorker.Finished then
      FActiveWorker := nil;
    Exit;
  end;

  logDirty := False;
  for i := 0 to High(events) do
  begin
    case events[i].Kind of
      ueLog:
        begin
          if FLogLines <> nil then
          begin
            FLogLines.Add(events[i].Text);
            while FLogLines.Count > 2000 do
              FLogLines.Delete(0);
            logDirty := True;
          end;
        end;
      uePhase:
        SetPhaseAndProgress(events[i].Phase, events[i].Progress);
      ueProgress:
        SetPhaseAndProgress(FCurrentPhase, events[i].Progress);
      ueBuiltCommit:
        begin
          FConfig.LastBuiltSha := events[i].Text;
          if not FConfig.DryRun then
            SaveUpdaterConfig(FConfig, FConfigIniPath);
        end;
      ueCheckDone:
        begin
          FStatus := events[i].Status;
          RenderStatusLabels(FStatus, FActiveWorker is TUpdaterCheckWorker);
          if FCurrentPhase = upChecking then
            SetPhaseAndProgress(upIdle, 0.0);
          FRunning := False;
          UpdateActionButtonsState();
          Invalidate();
        end;
      uePipelineDone:
        begin
          FStatus := events[i].Status;
          RenderStatusLabels(FStatus, True);
          if events[i].Success then
            doneProgress := 1.0
          else
            doneProgress := -1.0;
          SetPhaseAndProgress(events[i].Phase, doneProgress);
          FRunning := False;
          UpdateActionButtonsState();
          Invalidate();
        end;
    end;
  end;

  if logDirty then
    FlushLogView();

  if (not FRunning) and (FActiveWorker <> nil) and FActiveWorker.Finished then
    FActiveWorker := nil;
end;

procedure TBlaiseUpdaterWindow.HandleAppTimer(Sender: TObject);
begin
  DrainWorkerEvents();
end;

procedure TBlaiseUpdaterWindow.StartStatusCheck(AFetchRemote: Boolean);
var
  err: string;
begin
  if FRunning then Exit;
  PullConfigFromInputs();
  if not ValidateUpdaterConfig(FConfig, err) then
  begin
    AppendLogLine('Validation error: ' + err);
    Exit;
  end;

  if not AFetchRemote then
  begin
    FStatus := InspectLocalStatus(FConfig);
    RenderStatusLabels(FStatus, False);
    Exit;
  end;

  StopAndFreeWorker();
  FRunning := True;
  UpdateActionButtonsState();
  SetPhaseAndProgress(upChecking, 0.1);

  FActiveWorker := TUpdaterCheckWorker.Create(FConfig, True);
  FActiveWorker.Start();
end;

procedure TBlaiseUpdaterWindow.StartPipeline(ALocalOnly: Boolean);
var
  err: string;
begin
  if FRunning then Exit;
  PullConfigFromInputs();
  if not ValidateUpdaterConfig(FConfig, err) then
  begin
    SetPhaseAndProgress(upFailed, 0.0);
    AppendLogLine('ERROR: ' + err);
    if not FConfig.DryRun then
      FtShowWarning('Invalid Configuration', 'Cannot start bootstrap pipeline.', err);
    Exit;
  end;

  if not FConfig.DryRun then
    SaveUpdaterConfig(FConfig, FConfigIniPath);

  ClearLog();
  if ALocalOnly then
    AppendLogLine('=== Starting local Blaise rolling bootstrap ===')
  else
    AppendLogLine('=== Starting GitHub update and rolling bootstrap ===');

  StopAndFreeWorker();
  FRunning := True;
  UpdateActionButtonsState();
  SetPhaseAndProgress(upSyncRepo, 0.02);

  FActiveWorker := TUpdaterPipelineWorker.Create(FConfig, ALocalOnly);
  FActiveWorker.Start();
end;

procedure TBlaiseUpdaterWindow.SetDryRun(AValue: Boolean);
begin
  FConfig.DryRun := AValue;
end;

procedure TBlaiseUpdaterWindow.SetDarkMode(AValue: Boolean);
begin
  FtApp().DarkMode := AValue;
  UpdateThemeButtonLabel();
  Invalidate();
end;

procedure TBlaiseUpdaterWindow.HandleBrowseWorkspaceClick(Sender: TObject);
var
  startDir, picked: string;
begin
  if FRunning then Exit;
  PullConfigFromInputs();
  startDir := FConfig.WorkspaceDir;
  if not DirectoryExists(startDir) then
    startDir := GetEnvironmentVariable('HOME');
  picked := FtDialogSelectFolder('Select Blaise Workspace Directory', startDir);
  if picked <> '' then
  begin
    FConfig.WorkspaceDir := picked;
    if FTxtWorkspaceDir <> nil then
      FTxtWorkspaceDir.Text := picked;
    StartStatusCheck(False);
  end;
end;

procedure TBlaiseUpdaterWindow.HandleCheckUpdatesClick(Sender: TObject);
begin
  StartStatusCheck(True);
end;

procedure TBlaiseUpdaterWindow.HandleThemeToggleClick(Sender: TObject);
begin
  SetDarkMode(not FtApp().DarkMode);
end;

procedure TBlaiseUpdaterWindow.HandleClearLogClick(Sender: TObject);
begin
  ClearLog();
end;

procedure TBlaiseUpdaterWindow.HandleAbortClick(Sender: TObject);
begin
  if FRunning and (FActiveWorker <> nil) then
  begin
    AppendLogLine('>>> Abort requested by user...');
    FActiveWorker.RequestAbort();
  end;
end;

procedure TBlaiseUpdaterWindow.HandleBootstrapLocalClick(Sender: TObject);
begin
  StartPipeline(True);
end;

procedure TBlaiseUpdaterWindow.HandleUpdateClick(Sender: TObject);
begin
  StartPipeline(False);
end;

end.
