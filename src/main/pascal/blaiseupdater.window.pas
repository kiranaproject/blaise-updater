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
    FActiveTarget  : TUpdaterTarget;
    FRemoteChecked : Boolean;
    FStatus        : TLocalBlaiseStatus;
    FAllStatus     : TAllTargetStatus;
    FCurrentPhase  : TUpdaterPhase;
    FActiveWorker  : TUpdaterThreadBase;
    FRunning       : Boolean;
    FPopulating    : Boolean;
    FLogLines      : TList<string>;

    // UI widgets resolved from FTML
    FSegTarget          : TFtSegmentedControl;
    FChkIncludeBlaise   : TFtCheckBox;
    FChkIncludeBlaiseUI : TFtCheckBox;
    FChkIncludeHexagram : TFtCheckBox;
    FLblStatusHeading   : TFtLabel;
    FLblActiveKey       : TFtLabel;
    FLblLocalValue      : TFtLabel;
    FLblActiveValue     : TFtLabel;
    FLblRemoteValue     : TFtLabel;
    FLblConfigHeading   : TFtLabel;
    FTxtWorkspaceDir    : TFtTextInput;
    FBtnBrowseWorkspace : TFtButton;
    FTxtRepoUrl         : TFtTextInput;
    FTxtBranch          : TFtTextInput;
    FTxtTargetRef       : TFtTextInput;
    FLblSeedTag         : TFtLabel;
    FTxtSeedTag         : TFtTextInput;
    FLblBinDir          : TFtLabel;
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
    procedure HandleTargetSelect(Sender: TObject; ASelectedIndex: Int32; const AText: string);
    procedure HandleIncludeCheckChange(Sender: TObject; AChecked: Boolean);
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
    procedure SelectTarget(ATarget: TUpdaterTarget);
    procedure StartStatusCheck(AFetchRemote: Boolean);
    procedure StartPipeline(ALocalOnly: Boolean);
    procedure SetDryRun(AValue: Boolean);
    procedure SetDarkMode(AValue: Boolean);

    property ActiveTarget: TUpdaterTarget read FActiveTarget;
    property CurrentPhase: TUpdaterPhase read FCurrentPhase;
    property IsRunning: Boolean read FRunning;
    property Config: TUpdaterConfig read FConfig;
    property LocalStatus: TLocalBlaiseStatus read FStatus;
    property AllStatus: TAllTargetStatus read FAllStatus;
  end;

implementation

constructor TBlaiseUpdaterWindow.Create(const ACustomIniPath: string; AAutoCheck: Boolean);
begin
  ApplyBlaiseUpdaterStyles();
  inherited Create(900, 760, 'Blaise Toolchain Updater', 'TBlaiseUpdaterWindow');

  FConfigIniPath := ACustomIniPath;
  FAutoCheck := AAutoCheck;
  FConfig := LoadUpdaterConfig(FConfigIniPath);
  FActiveTarget := utBlaise;
  FRemoteChecked := False;
  FCurrentPhase := upIdle;
  FActiveWorker := nil;
  FRunning := False;
  FPopulating := False;
  FLogLines := TList<string>.Create();
  ClearLocalBlaiseStatus(FStatus);
  ClearAllTargetStatus(FAllStatus);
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
  w := FindWidget('segTarget');
  if w is TFtSegmentedControl then
  begin
    FSegTarget := TFtSegmentedControl(w);
    FSegTarget.OnSelect := @HandleTargetSelect;
  end;

  w := FindWidget('chkIncludeBlaise');
  if w is TFtCheckBox then
  begin
    FChkIncludeBlaise := TFtCheckBox(w);
    FChkIncludeBlaise.OnChange := @HandleIncludeCheckChange;
  end;

  w := FindWidget('chkIncludeBlaiseUI');
  if w is TFtCheckBox then
  begin
    FChkIncludeBlaiseUI := TFtCheckBox(w);
    FChkIncludeBlaiseUI.OnChange := @HandleIncludeCheckChange;
  end;

  w := FindWidget('chkIncludeHexagram');
  if w is TFtCheckBox then
  begin
    FChkIncludeHexagram := TFtCheckBox(w);
    FChkIncludeHexagram.OnChange := @HandleIncludeCheckChange;
  end;

  w := FindWidget('lblStatusHeading');
  if w is TFtLabel then FLblStatusHeading := TFtLabel(w);

  w := FindWidget('lblActiveKey');
  if w is TFtLabel then FLblActiveKey := TFtLabel(w);

  w := FindWidget('lblLocalValue');
  if w is TFtLabel then FLblLocalValue := TFtLabel(w);

  w := FindWidget('lblActiveValue');
  if w is TFtLabel then FLblActiveValue := TFtLabel(w);

  w := FindWidget('lblRemoteValue');
  if w is TFtLabel then FLblRemoteValue := TFtLabel(w);

  w := FindWidget('lblConfigHeading');
  if w is TFtLabel then FLblConfigHeading := TFtLabel(w);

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

  w := FindWidget('lblSeedTag');
  if w is TFtLabel then FLblSeedTag := TFtLabel(w);

  w := FindWidget('txtSeedTag');
  if w is TFtTextInput then FTxtSeedTag := TFtTextInput(w);

  w := FindWidget('lblBinDir');
  if w is TFtLabel then FLblBinDir := TFtLabel(w);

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
var
  view: TComponentRepoConfig;
  showSeed, showBin: Boolean;
begin
  FPopulating := True;
  try
    if (FSegTarget <> nil) and (FSegTarget.SelectedIndex <> Ord(FActiveTarget)) then
      FSegTarget.SelectedIndex := Ord(FActiveTarget);

  if FChkIncludeBlaise <> nil then FChkIncludeBlaise.Checked := FConfig.BlaiseEnabled;
  if FChkIncludeBlaiseUI <> nil then FChkIncludeBlaiseUI.Checked := FConfig.BlaiseUI.Enabled;
  if FChkIncludeHexagram <> nil then FChkIncludeHexagram.Checked := FConfig.Hexagram.Enabled;

  view := GetTargetRepoView(FConfig, FActiveTarget);

  if FLblStatusHeading <> nil then
    FLblStatusHeading.Text := TargetName(FActiveTarget) + ' — Status';
  if FLblConfigHeading <> nil then
    FLblConfigHeading.Text := TargetName(FActiveTarget) + ' — Configuration';

  if FLblActiveKey <> nil then
  begin
    case FActiveTarget of
      utBlaiseUI: FLblActiveKey.Text := 'Installed Pkg:';
      utHexagram: FLblActiveKey.Text := 'Built Binaries:';
    else
      FLblActiveKey.Text := 'Active Binary:';
    end;
  end;

  if FTxtWorkspaceDir <> nil then FTxtWorkspaceDir.Text := view.WorkspaceDir;
  if FTxtRepoUrl <> nil then FTxtRepoUrl.Text := view.RepoUrl;
  if FTxtBranch <> nil then FTxtBranch.Text := view.Branch;
  if FTxtTargetRef <> nil then FTxtTargetRef.Text := view.TargetRef;

  showSeed := (FActiveTarget = utBlaise);
  if FLblSeedTag <> nil then FLblSeedTag.Visible := showSeed;
  if FTxtSeedTag <> nil then
  begin
    FTxtSeedTag.Visible := showSeed;
    FTxtSeedTag.Text := FConfig.SeedReleaseTag;
  end;

  showBin := (FActiveTarget = utBlaise) or (FActiveTarget = utHexagram);
  if FLblBinDir <> nil then FLblBinDir.Visible := showBin;
  if FTxtBinDir <> nil then
  begin
    FTxtBinDir.Visible := showBin;
    FTxtBinDir.Text := FConfig.BinInstallDir;
  end;

  case FActiveTarget of
    utBlaise:
      begin
        if FChkFastDirectFirst <> nil then
        begin
          FChkFastDirectFirst.Visible := True;
          FChkFastDirectFirst.Text := 'Try 1-step direct build first';
          FChkFastDirectFirst.Checked := FConfig.FastDirectFirst;
        end;
        if FChkVerifyFixpoint <> nil then
        begin
          FChkVerifyFixpoint.Visible := True;
          FChkVerifyFixpoint.Text := 'Verify Self-Hosting Fixpoint';
          FChkVerifyFixpoint.Checked := FConfig.VerifyFixpoint;
        end;
        if FChkInstallSymlinks <> nil then
        begin
          FChkInstallSymlinks.Visible := True;
          FChkInstallSymlinks.Text := 'Install Symlinks (blaise, pdr)';
          FChkInstallSymlinks.Checked := FConfig.InstallSymlinks;
        end;
        if FChkPasbuildStage <> nil then
        begin
          FChkPasbuildStage.Visible := True;
          FChkPasbuildStage.Text := 'Stage Compiler via PasBuild';
          FChkPasbuildStage.Checked := FConfig.PasbuildBuildCompiler;
        end;
      end;

    utBlaiseUI:
      begin
        if FChkFastDirectFirst <> nil then
        begin
          FChkFastDirectFirst.Visible := True;
          FChkFastDirectFirst.Text := 'Run BlaiseUI tests (pasbuild test)';
          FChkFastDirectFirst.Checked := FConfig.BlaiseUI.RunTests;
        end;
        if FChkVerifyFixpoint <> nil then
        begin
          FChkVerifyFixpoint.Visible := True;
          FChkVerifyFixpoint.Text := 'Clean build (--no-incremental)';
          FChkVerifyFixpoint.Checked := FConfig.BlaiseUI.NoIncremental;
        end;
        if FChkInstallSymlinks <> nil then FChkInstallSymlinks.Visible := False;
        if FChkPasbuildStage <> nil then FChkPasbuildStage.Visible := False;
      end;

    utHexagram:
      begin
        if FChkFastDirectFirst <> nil then
        begin
          FChkFastDirectFirst.Visible := True;
          FChkFastDirectFirst.Text := 'Run Hexagram tests (pasbuild test)';
          FChkFastDirectFirst.Checked := FConfig.Hexagram.RunTests;
        end;
        if FChkVerifyFixpoint <> nil then
        begin
          FChkVerifyFixpoint.Visible := True;
          FChkVerifyFixpoint.Text := 'Clean build (--no-incremental)';
          FChkVerifyFixpoint.Checked := FConfig.Hexagram.NoIncremental;
        end;
        if FChkInstallSymlinks <> nil then
        begin
          FChkInstallSymlinks.Visible := True;
          FChkInstallSymlinks.Text := 'Install Symlinks (hexagram, hexagram-cli)';
          FChkInstallSymlinks.Checked := FConfig.Hexagram.InstallSymlinks;
        end;
        if FChkPasbuildStage <> nil then FChkPasbuildStage.Visible := False;
      end;
  end;
  finally
    FPopulating := False;
  end;
end;

procedure TBlaiseUpdaterWindow.PullConfigFromInputs();
var
  view: TComponentRepoConfig;
begin
  if FPopulating then Exit;
  if FChkIncludeBlaise <> nil then FConfig.BlaiseEnabled := FChkIncludeBlaise.Checked;
  if FChkIncludeBlaiseUI <> nil then FConfig.BlaiseUI.Enabled := FChkIncludeBlaiseUI.Checked;
  if FChkIncludeHexagram <> nil then FConfig.Hexagram.Enabled := FChkIncludeHexagram.Checked;

  view := GetTargetRepoView(FConfig, FActiveTarget);
  if FTxtWorkspaceDir <> nil then view.WorkspaceDir := ExpandHomePath(FTxtWorkspaceDir.Text);
  if FTxtRepoUrl <> nil then view.RepoUrl := Trim(FTxtRepoUrl.Text);
  if FTxtBranch <> nil then view.Branch := Trim(FTxtBranch.Text);
  if FTxtTargetRef <> nil then view.TargetRef := Trim(FTxtTargetRef.Text);

  case FActiveTarget of
    utBlaise:
      begin
        if FTxtSeedTag <> nil then FConfig.SeedReleaseTag := Trim(FTxtSeedTag.Text);
        if FTxtBinDir <> nil then FConfig.BinInstallDir := ExpandHomePath(FTxtBinDir.Text);
        if FChkFastDirectFirst <> nil then FConfig.FastDirectFirst := FChkFastDirectFirst.Checked;
        if FChkVerifyFixpoint <> nil then FConfig.VerifyFixpoint := FChkVerifyFixpoint.Checked;
        if FChkInstallSymlinks <> nil then view.InstallSymlinks := FChkInstallSymlinks.Checked;
        if FChkPasbuildStage <> nil then FConfig.PasbuildBuildCompiler := FChkPasbuildStage.Checked;
      end;

    utBlaiseUI:
      begin
        if FChkFastDirectFirst <> nil then view.RunTests := FChkFastDirectFirst.Checked;
        if FChkVerifyFixpoint <> nil then view.NoIncremental := FChkVerifyFixpoint.Checked;
      end;

    utHexagram:
      begin
        if FTxtBinDir <> nil then FConfig.BinInstallDir := ExpandHomePath(FTxtBinDir.Text);
        if FChkFastDirectFirst <> nil then view.RunTests := FChkFastDirectFirst.Checked;
        if FChkVerifyFixpoint <> nil then view.NoIncremental := FChkVerifyFixpoint.Checked;
        if FChkInstallSymlinks <> nil then view.InstallSymlinks := FChkInstallSymlinks.Checked;
      end;
  end;

  SetTargetRepoView(FConfig, FActiveTarget, view);
end;

procedure TBlaiseUpdaterWindow.UpdateActionButtonsState();
begin
  if FBtnCheckUpdates <> nil then FBtnCheckUpdates.Enabled := not FRunning;
  if FBtnBootstrapLocal <> nil then FBtnBootstrapLocal.Enabled := not FRunning;
  if FBtnUpdate <> nil then FBtnUpdate.Enabled := not FRunning;
  if FBtnBrowseWorkspace <> nil then FBtnBrowseWorkspace.Enabled := not FRunning;
  if FBtnAbort <> nil then FBtnAbort.Enabled := FRunning;
  if FChkIncludeBlaise <> nil then FChkIncludeBlaise.Enabled := not FRunning;
  if FChkIncludeBlaiseUI <> nil then FChkIncludeBlaiseUI.Enabled := not FRunning;
  if FChkIncludeHexagram <> nil then FChkIncludeHexagram.Enabled := not FRunning;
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
  view: TComponentRepoConfig;
  localTxt, activeTxt, remoteTxt: string;
begin
  view := GetTargetRepoView(FConfig, AStatus.Target);

  if FLblLocalValue <> nil then
  begin
    if not AStatus.WorkspaceExists then
      localTxt := 'Not cloned yet (ready to initialize workspace)'
    else if not AStatus.IsGitRepo then
    begin
      if (AStatus.Target <> utBlaise) and (AStatus.ProjectVersion <> '') then
        localTxt := 'Unpacked project (' + AStatus.ProjectVersion + ', no .git)'
      else
        localTxt := 'Directory exists (no .git repository found)';
    end
    else
    begin
      localTxt := AStatus.CurrentBranch;
      if AStatus.LocalCommitShort <> '' then
        localTxt := localTxt + ' @ ' + AStatus.LocalCommitShort;
      if AStatus.LocalDescribeTag <> '' then
        localTxt := localTxt + ' (' + AStatus.LocalDescribeTag + ')'
      else if AStatus.ProjectVersion <> '' then
        localTxt := localTxt + ' (' + AStatus.ProjectVersion + ')';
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
      if (AStatus.Target = utHexagram) and (AStatus.DependencySummary <> '') then
        activeTxt := activeTxt + '  |  ' + AStatus.DependencySummary;
    end
    else if AStatus.Target = utBlaiseUI then
      activeTxt := 'Not installed in ~/.pasbuild/repository'
    else if AStatus.Target = utHexagram then
      activeTxt := 'Not built yet  |  ' + AStatus.DependencySummary
    else
      activeTxt := 'None built yet (will download release seed)';
    FLblActiveValue.Text := activeTxt;
  end;

  if FLblRemoteValue <> nil then
  begin
    if not ARemoteChecked then
    begin
      if (AStatus.Target = utBlaise) and (AStatus.AvailableSeedTags <> '') then
        remoteTxt := 'Cached seeds: ' + AStatus.AvailableSeedTags + '  (click Check Updates to query GitHub)'
      else if (AStatus.Target <> utBlaise) and (AStatus.DependencySummary <> '') then
        remoteTxt := AStatus.DependencySummary + '  (click Check Updates to query GitHub)'
      else
        remoteTxt := 'Click Check Updates to query GitHub and remote branch head';
    end
    else
    begin
      remoteTxt := '';
      if AStatus.RemoteLatestTag <> '' then
        remoteTxt := 'Release ' + AStatus.RemoteLatestTag;
      if AStatus.RemoteHeadShort <> '' then
      begin
        if remoteTxt <> '' then remoteTxt := remoteTxt + '  |  ';
        remoteTxt := remoteTxt + view.Branch + ' @ ' + AStatus.RemoteHeadShort;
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
          case events[i].Target of
            utBlaiseUI: FConfig.BlaiseUI.LastBuiltSha := events[i].Text;
            utHexagram: FConfig.Hexagram.LastBuiltSha := events[i].Text;
          else
            FConfig.LastBuiltSha := events[i].Text;
          end;
          if not FConfig.DryRun then
            SaveUpdaterConfig(FConfig, FConfigIniPath);
        end;
      ueCheckDone:
        begin
          if FActiveWorker is TUpdaterCheckWorker then
            FRemoteChecked := True;
          FAllStatus := events[i].AllStatus;
          FStatus := FAllStatus.Items[Ord(FActiveTarget)];
          RenderStatusLabels(FStatus, FRemoteChecked);
          if FCurrentPhase = upChecking then
            SetPhaseAndProgress(upIdle, 0.0);
          FRunning := False;
          UpdateActionButtonsState();
          Invalidate();
        end;
      uePipelineDone:
        begin
          FRemoteChecked := True;
          FAllStatus := events[i].AllStatus;
          FStatus := FAllStatus.Items[Ord(FActiveTarget)];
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

procedure TBlaiseUpdaterWindow.SelectTarget(ATarget: TUpdaterTarget);
begin
  if not FRunning then
    PullConfigFromInputs();
  FActiveTarget := ATarget;
  PopulateInputsFromConfig();
  FStatus := FAllStatus.Items[Ord(FActiveTarget)];
  RenderStatusLabels(FStatus, FRemoteChecked);
  Invalidate();
end;

procedure TBlaiseUpdaterWindow.HandleTargetSelect(Sender: TObject; ASelectedIndex: Int32; const AText: string);
begin
  if FPopulating or FRunning then Exit;
  if (ASelectedIndex >= 0) and (ASelectedIndex <= Ord(High(TUpdaterTarget))) then
    SelectTarget(TUpdaterTarget(ASelectedIndex));
end;

procedure TBlaiseUpdaterWindow.HandleIncludeCheckChange(Sender: TObject; AChecked: Boolean);
begin
  if FPopulating or FRunning then Exit;
  PullConfigFromInputs();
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
    if not AFetchRemote then
    begin
      FAllStatus := InspectAllTargetsStatus(FConfig);
      FStatus := FAllStatus.Items[Ord(FActiveTarget)];
      RenderStatusLabels(FStatus, FRemoteChecked);
    end;
    Exit;
  end;

  if not AFetchRemote then
  begin
    FAllStatus := InspectAllTargetsStatus(FConfig);
    FStatus := FAllStatus.Items[Ord(FActiveTarget)];
    RenderStatusLabels(FStatus, FRemoteChecked);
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
  err, summary: string;
begin
  if FRunning then Exit;
  PullConfigFromInputs();
  if not ValidateUpdaterConfig(FConfig, err) then
  begin
    SetPhaseAndProgress(upFailed, 0.0);
    AppendLogLine('ERROR: ' + err);
    if not FConfig.DryRun then
      FtShowWarning('Invalid Configuration', 'Cannot start build pipeline.', err);
    Exit;
  end;

  if not FConfig.DryRun then
    SaveUpdaterConfig(FConfig, FConfigIniPath);

  summary := '';
  if FConfig.BlaiseEnabled then summary := summary + 'Blaise';
  if FConfig.BlaiseUI.Enabled then
  begin
    if summary <> '' then summary := summary + ' -> ';
    summary := summary + 'BlaiseUI';
  end;
  if FConfig.Hexagram.Enabled then
  begin
    if summary <> '' then summary := summary + ' -> ';
    summary := summary + 'Hexagram';
  end;

  ClearLog();
  if ALocalOnly then
    AppendLogLine('=== Starting local build pipeline: ' + summary + ' ===')
  else
    AppendLogLine('=== Starting GitHub update pipeline: ' + summary + ' ===');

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
  view: TComponentRepoConfig;
  startDir, picked: string;
begin
  if FRunning then Exit;
  PullConfigFromInputs();
  view := GetTargetRepoView(FConfig, FActiveTarget);
  startDir := view.WorkspaceDir;
  if not DirectoryExists(startDir) then
    startDir := GetEnvironmentVariable('HOME');
  picked := FtDialogSelectFolder('Select ' + TargetName(FActiveTarget) + ' Workspace Directory', startDir);
  if picked <> '' then
  begin
    view.WorkspaceDir := picked;
    SetTargetRepoView(FConfig, FActiveTarget, view);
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
