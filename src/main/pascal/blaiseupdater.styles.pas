// blaiseupdater.styles.pas — theme and dark mode CSS rules for blaise-updater
// Copyright (c) 2026 Dio Affriza — SPDX-License-Identifier: MPL-2.0

unit BlaiseUpdater.Styles;

{$mode objfpc}{$H+}

interface

procedure ApplyBlaiseUpdaterStyles();

implementation

uses
  SysUtils, Floria.Toolkit;

const
  UPDATER_CSS =
    'window#mainWindow, #mainWindow {' + LineEnding +
    '    background-color: #f4f5f8;' + LineEnding +
    '    color: #1e293b;' + LineEnding +
    '}' + LineEnding +
    'window#mainWindow.dark, #mainWindow.dark {' + LineEnding +
    '    background-color: #18181b;' + LineEnding +
    '    color: #f1f5f9;' + LineEnding +
    '}' + LineEnding +
    'container#headerBar, #headerBar {' + LineEnding +
    '    background-color: #fbfbfd;' + LineEnding +
    '    border-bottom: 1px solid rgba(0, 0, 0, 0.08);' + LineEnding +
    '}' + LineEnding +
    'container#headerBar.dark, #headerBar.dark, window.dark #headerBar {' + LineEnding +
    '    background-color: #202026;' + LineEnding +
    '    border-bottom: 1px solid rgba(255, 255, 255, 0.08);' + LineEnding +
    '}' + LineEnding +
    'container#footerBar, #footerBar {' + LineEnding +
    '    background-color: #fbfbfd;' + LineEnding +
    '    border-top: 1px solid rgba(0, 0, 0, 0.08);' + LineEnding +
    '}' + LineEnding +
    'container#footerBar.dark, #footerBar.dark, window.dark #footerBar {' + LineEnding +
    '    background-color: #202026;' + LineEnding +
    '    border-top: 1px solid rgba(255, 255, 255, 0.08);' + LineEnding +
    '}' + LineEnding +
    'container.updater-card, .updater-card {' + LineEnding +
    '    background-color: #ffffff;' + LineEnding +
    '    border-radius: 12px;' + LineEnding +
    '    border: 1px solid rgba(0, 0, 0, 0.08);' + LineEnding +
    '    box-shadow: none;' + LineEnding +
    '}' + LineEnding +
    'window.dark container.updater-card, window.dark .updater-card, container.updater-card.dark, .updater-card.dark {' + LineEnding +
    '    background-color: #24242c;' + LineEnding +
    '    border-radius: 12px;' + LineEnding +
    '    border: 1px solid rgba(255, 255, 255, 0.08);' + LineEnding +
    '    box-shadow: none;' + LineEnding +
    '}' + LineEnding +
    'container.card-divider, .card-divider {' + LineEnding +
    '    background-color: rgba(0, 0, 0, 0.08);' + LineEnding +
    '}' + LineEnding +
    'window.dark container.card-divider, window.dark .card-divider {' + LineEnding +
    '    background-color: rgba(255, 255, 255, 0.08);' + LineEnding +
    '}' + LineEnding +
    'label, text {' + LineEnding +
    '    color: #1e293b;' + LineEnding +
    '}' + LineEnding +
    'window.dark label, window.dark text, .dark label, .dark text {' + LineEnding +
    '    color: #f1f5f9;' + LineEnding +
    '}' + LineEnding +
    'label.dim, text.dim {' + LineEnding +
    '    color: #64748b;' + LineEnding +
    '}' + LineEnding +
    'window.dark label.dim, window.dark text.dim, .dark label.dim, .dark text.dim {' + LineEnding +
    '    color: #94a3b8;' + LineEnding +
    '}' + LineEnding +
    'button#btnUpdate, #btnUpdate {' + LineEnding +
    '    background-color: #2563eb;' + LineEnding +
    '    color: #ffffff;' + LineEnding +
    '    border-radius: 6px;' + LineEnding +
    '}' + LineEnding +
    'button#btnAbort, #btnAbort {' + LineEnding +
    '    background-color: #dc2626;' + LineEnding +
    '    color: #ffffff;' + LineEnding +
    '    border-radius: 6px;' + LineEnding +
    '}' + LineEnding +
    'button#btnAbort:disabled, #btnAbort:disabled {' + LineEnding +
    '    background-color: #e2e8f0;' + LineEnding +
    '    color: #94a3b8;' + LineEnding +
    '}' + LineEnding +
    'window.dark button#btnAbort:disabled, window.dark #btnAbort:disabled {' + LineEnding +
    '    background-color: #2e2e38;' + LineEnding +
    '    color: #64748b;' + LineEnding +
    '}' + LineEnding +
    'textarea#txtLog, #txtLog {' + LineEnding +
    '    background-color: #0f172a;' + LineEnding +
    '    color: #cbd5e1;' + LineEnding +
    '    border-radius: 8px;' + LineEnding +
    '}' + LineEnding +
    '';

procedure ApplyBlaiseUpdaterStyles();
begin
  FtApp().AppendCssString(UPDATER_CSS);
end;

end.
