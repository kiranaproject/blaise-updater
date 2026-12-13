// blaiseupdater.model.test.pas — unit tests for blaise-updater parsers and config
// Copyright (c) 2026 Dio Affriza — SPDX-License-Identifier: MPL-2.0

unit BlaiseUpdater.Model.Test;

interface

uses
  Classes, SysUtils, Math, blaise.testing,
  Floria.Toolkit.Types,
  BlaiseUpdater.Model, BlaiseUpdater.Worker;

type
  TBlaiseUpdaterModelTest = class(TTestCase)
  published
    procedure TestDefaultAndIniRoundTrip();
    procedure TestConfigValidation();
    procedure TestParseGitHubReleaseJson();
    procedure TestParseGitLsRemoteSha();
    procedure TestParseBootstrapAndInstalledLines();
    procedure TestSelfContainedCfgAndPlatform();
    procedure TestInspectMissingAndExistingWorkspace();
  end;

implementation

function libc_getpid(): Int32; external name 'getpid';

procedure TBlaiseUpdaterModelTest.TestDefaultAndIniRoundTrip();
var
  tmpIni: string;
  cfg, loaded: TUpdaterConfig;
begin
  tmpIni := Format('/tmp/blaise_updater_test_%d_%d.ini', [libc_getpid(), Random(100000)]);
  try
    cfg := DefaultUpdaterConfig();
    cfg.WorkspaceDir := '/tmp/blaise_ws_test';
    cfg.RepoUrl := 'https://github.com/example/blaise.git';
    cfg.Branch := 'develop';
    cfg.TargetRef := 'deadbeef';
    cfg.SeedReleaseTag := 'v0.16.2';
    cfg.LastBuiltSha := 'faaf9818';
    cfg.FastDirectFirst := False;
    cfg.VerifyFixpoint := False;
    cfg.InstallSymlinks := False;
    cfg.PasbuildBuildCompiler := False;

    SaveUpdaterConfig(cfg, tmpIni);
    loaded := LoadUpdaterConfig(tmpIni);

    AssertEquals('WorkspaceDir preserved', cfg.WorkspaceDir, loaded.WorkspaceDir);
    AssertEquals('RepoUrl preserved', cfg.RepoUrl, loaded.RepoUrl);
    AssertEquals('Branch preserved', cfg.Branch, loaded.Branch);
    AssertEquals('TargetRef preserved', cfg.TargetRef, loaded.TargetRef);
    AssertEquals('SeedReleaseTag preserved', cfg.SeedReleaseTag, loaded.SeedReleaseTag);
    AssertEquals('LastBuiltSha preserved', cfg.LastBuiltSha, loaded.LastBuiltSha);
    AssertFalse('FastDirectFirst preserved', loaded.FastDirectFirst);
    AssertFalse('VerifyFixpoint preserved', loaded.VerifyFixpoint);
    AssertFalse('InstallSymlinks preserved', loaded.InstallSymlinks);
    AssertFalse('PasbuildBuildCompiler preserved', loaded.PasbuildBuildCompiler);
  finally
    if FileExists(tmpIni) then
      DeleteFile(tmpIni);
  end;
end;

procedure TBlaiseUpdaterModelTest.TestConfigValidation();
var
  cfg: TUpdaterConfig;
  err: string;
begin
  cfg := DefaultUpdaterConfig();
  AssertTrue('Default config is valid', ValidateUpdaterConfig(cfg, err));

  cfg.WorkspaceDir := '';
  AssertFalse('Empty workspace fails', ValidateUpdaterConfig(cfg, err));
  AssertTrue('Error message returned', err <> '');

  cfg := DefaultUpdaterConfig();
  cfg.Branch := '';
  AssertFalse('Empty branch fails', ValidateUpdaterConfig(cfg, err));

  cfg := DefaultUpdaterConfig();
  cfg.BinInstallDir := '';
  cfg.InstallSymlinks := True;
  AssertFalse('Empty bin dir fails when symlinks enabled', ValidateUpdaterConfig(cfg, err));

  cfg.InstallSymlinks := False;
  AssertTrue('Empty bin dir allowed when symlinks disabled', ValidateUpdaterConfig(cfg, err));
end;

procedure TBlaiseUpdaterModelTest.TestParseGitHubReleaseJson();
const
  SampleJson =
    '{' +
    '  "tag_name": "v0.16.2",' +
    '  "published_at": "2026-12-04T11:32:00Z",' +
    '  "assets": [' +
    '    { "name": "blaise-v0.16.2-macos-arm64.tar.gz", "browser_download_url": "https://example.com/mac.tar.gz" },' +
    '    { "name": "blaise-v0.16.2-linux-x86_64.tar.gz", "browser_download_url": "https://example.com/linux64.tar.gz" }' +
    '  ]' +
    '}';
var
  rel: TRemoteReleaseInfo;
begin
  rel := ParseGitHubReleaseJson(SampleJson, 'linux-x86_64');
  AssertTrue('Sample GitHub JSON parses cleanly', rel.Valid);
  AssertEquals('TagName extracted', 'v0.16.2', rel.TagName);
  AssertEquals('PublishedAt extracted', '2026-12-04T11:32:00Z', rel.PublishedAt);
  AssertEquals('Exact architecture asset URL selected', 'https://example.com/linux64.tar.gz', rel.TarballUrl);

  rel := ParseGitHubReleaseJson('{"message":"API rate limit exceeded"}', 'linux-x86_64');
  AssertFalse('Rate limit JSON is marked invalid', rel.Valid);
  AssertTrue('Error preserves API message', Pos('rate limit', rel.ErrorMessage) >= 0);
end;

procedure TBlaiseUpdaterModelTest.TestParseGitLsRemoteSha();
const
  LsOut =
    '1111111111111111111111111111111111111111' + #9 + 'HEAD' + LineEnding +
    'a25a5fce99999999999999999999999999999999' + #9 + 'refs/heads/master' + LineEnding +
    '2222222222222222222222222222222222222222' + #9 + 'refs/heads/next' + LineEnding;
begin
  AssertEquals('Matches exact branch ref', 'a25a5fce99999999999999999999999999999999',
    ParseGitLsRemoteSha(LsOut, 'master'));
  AssertEquals('Matches alternate branch ref', '2222222222222222222222222222222222222222',
    ParseGitLsRemoteSha(LsOut, 'next'));
  AssertEquals('Empty on empty output', '', ParseGitLsRemoteSha('', 'master'));
end;

procedure TBlaiseUpdaterModelTest.TestParseBootstrapAndInstalledLines();
var
  idx, tot: Int32;
  desc, binPath, ver: string;
begin
  AssertTrue('Parses rolling bootstrap step line',
    ParseBootstrapProgressLine('[7/24] a25a5fce  release: v0.16.2', idx, tot, desc));
  AssertEquals('Step index', 7, idx);
  AssertEquals('Step total', 24, tot);
  AssertEquals('Step desc', 'a25a5fce  release: v0.16.2', desc);

  AssertFalse('Ignores non-progress lines',
    ParseBootstrapProgressLine('Rolling bootstrap starting...', idx, tot, desc));

  AssertTrue('Parses Installed line',
    ParseRollingInstalledLine('Installed: /home/afumi/blaise/files/releases/v0.16.2-pre/blaise  [version 0.16.2]',
      binPath, ver));
  AssertEquals('Installed binary path', '/home/afumi/blaise/files/releases/v0.16.2-pre/blaise', binPath);
  AssertEquals('Installed version', '0.16.2', ver);
end;

procedure TBlaiseUpdaterModelTest.TestSelfContainedCfgAndPlatform();
var
  cfgText, tmpDir, fileA, fileB, fileC: string;
  sz: Int64;
begin
  cfgText := BuildSelfContainedCfgContent();
  AssertTrue('Includes relative rtl-src', Pos('rtl-src=../../compiler/src/main/pascal', cfgText) >= 0);
  AssertTrue('Includes relative unit-path', Pos('unit-path=../../stdlib/src/main/pascal', cfgText) >= 0);
  AssertTrue('Platform suffix starts with linux-', Pos('linux-', DetectHostPlatformSuffix()) = 0);
  AssertEquals('Repo API derivation works', 'https://api.github.com/repos/graemeg/blaise/releases/latest',
    DeriveGitHubApiLatestReleaseUrl('https://github.com/graemeg/blaise.git'));
  AssertEquals('PreRelease dir normalizes snapshot', 'v0.16.2-pre', ComputePreReleaseDirName('0.16.2-SNAPSHOT'));
  AssertEquals('PreRelease dir normalizes release', 'v0.17.0-pre', ComputePreReleaseDirName('0.17.0'));

  tmpDir := Format('/tmp/bu_cmp_test_%d', [libc_getpid()]);
  ForceDirectories(tmpDir);
  fileA := tmpDir + '/a.bin';
  fileB := tmpDir + '/b.bin';
  fileC := tmpDir + '/c.bin';
  try
    FtWriteTextFile(fileA, 'identical-payload-1234' + LineEnding);
    FtWriteTextFile(fileB, 'identical-payload-1234' + LineEnding);
    FtWriteTextFile(fileC, 'different-payload-9999' + LineEnding);

    AssertTrue('Identical files pass byte compare', CompareFilesByteIdentical(fileA, fileB, sz));
    AssertTrue('Byte size reported > 0', sz > 0);
    AssertFalse('Different files fail byte compare', CompareFilesByteIdentical(fileA, fileC, sz));
  finally
    DeleteDirectoryRecursive(tmpDir);
  end;
  AssertFalse('Recursive delete removes temp dir', DirectoryExists(tmpDir));
end;

procedure TBlaiseUpdaterModelTest.TestInspectMissingAndExistingWorkspace();
var
  cfg: TUpdaterConfig;
  st: TLocalBlaiseStatus;
begin
  cfg := DefaultUpdaterConfig();
  cfg.WorkspaceDir := '/tmp/nonexistent_blaise_ws_999999';
  st := InspectLocalStatus(cfg);
  AssertFalse('Missing workspace reported cleanly', st.WorkspaceExists);
  AssertFalse('Missing git repo reported cleanly', st.IsGitRepo);
  AssertEquals('No active binary in missing dir', '', st.ActiveBinaryPath);
end;

initialization
  RegisterTest(TBlaiseUpdaterModelTest);

end.
