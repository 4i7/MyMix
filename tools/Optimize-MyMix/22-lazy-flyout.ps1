# Defer the WPF flyout (including its view-model subscriptions) until the first open.
# Leave FlyoutWindow.Initialize, animation, native APIs and the mixer/settings holders intact.
function Replace-LazyFlyoutBlock([string]$Text, [string]$Old, [string]$New) {
    $Old = $Old.Replace("`r`n", "`n")
    $New = $New.Replace("`r`n", "`n")
    $count = [regex]::Matches($Text, [regex]::Escape($Old)).Count
    if ($count -ne 1) { throw "Unexpected lazy-flyout input ($count matches); review the upstream source." }
    return $Text.Replace($Old, $New)
}
$appPath = 'EarTrumpet/App.xaml.cs'
$appText = (Read-Text $appPath).Replace("`r`n", "`n")
if (-not $appText.Contains('private bool EnsureFlyoutInitialized()')) {
    $appText = Replace-LazyFlyoutBlock $appText (@'
        private FlyoutViewModel _flyoutViewModel;
'@) (@'
        private FlyoutViewModel _flyoutViewModel;
        private bool _isStartupComplete;
        private bool _isFlyoutInitializing;
'@)
    $appText = Replace-LazyFlyoutBlock $appText (@'

            _flyoutViewModel = new FlyoutViewModel(CollectionViewModel, () => _trayIcon.SetFocus(), Settings);
            FlyoutWindow = new FlyoutWindow(_flyoutViewModel);
            // Initialize the FlyoutWindow last because its Show/Hide cycle will pump messages, causing UI frames
            // to be executed, breaking the assumption that startup is complete.
            FlyoutWindow.Initialize();
'@) ('')
    $appText = Replace-LazyFlyoutBlock $appText (@'
Settings.FlyoutHotkeyTyped += () => _flyoutViewModel.OpenFlyout(InputType.Keyboard);
'@) (@'
Settings.FlyoutHotkeyTyped += () => OpenFlyout(InputType.Keyboard);
'@)
    $appText = Replace-LazyFlyoutBlock $appText (@'
_trayIcon.PrimaryInvoke += (_, type) => _flyoutViewModel.OpenFlyout(type);
'@) (@'
_trayIcon.PrimaryInvoke += (_, type) => OpenFlyout(type);
'@)
    $appText = Replace-LazyFlyoutBlock $appText (@'
            _trayIcon.IsVisible = true;

            if (_isSmokeTest)
            {
                Dispatcher.CurrentDispatcher.BeginInvoke(DispatcherPriority.ApplicationIdle, new Action(() => Shutdown(0)));
            }
        }

        private void trayIconScrolled
'@) (@'
            _trayIcon.IsVisible = true;
            _isStartupComplete = true;

            if (_isSmokeTest)
            {
                // Exercise the deferred WPF creation path as well as tray-only startup.
                Dispatcher.CurrentDispatcher.BeginInvoke(DispatcherPriority.ApplicationIdle, new Action(() =>
                {
                    if (FlyoutWindow != null || _flyoutViewModel != null || !EnsureFlyoutInitialized())
                    {
                        Shutdown(1);
                        return;
                    }

                    var window = FlyoutWindow;
                    if (_flyoutViewModel.State != FlyoutViewState.Hidden ||
                        !EnsureFlyoutInitialized() || !ReferenceEquals(window, FlyoutWindow))
                    {
                        Shutdown(1);
                        return;
                    }

                    Shutdown(0);
                }));
            }
        }

        private bool EnsureFlyoutInitialized()
        {
            if (!_isStartupComplete || _isFlyoutInitializing || IsShuttingDown || Dispatcher.HasShutdownStarted)
            {
                return false;
            }

            if (FlyoutWindow != null)
            {
                return true;
            }

            // Initialize pumps messages during Show/Hide. Suppress reentrant tray/hotkey requests
            // until the sole window has completed initialization, then reuse it on subsequent opens.
            _isFlyoutInitializing = true;
            try
            {
                var viewModel = new FlyoutViewModel(CollectionViewModel, () => _trayIcon.SetFocus(), Settings);
                var window = new FlyoutWindow(viewModel);
                window.Initialize();
                if (IsShuttingDown || Dispatcher.HasShutdownStarted)
                {
                    return false;
                }

                _flyoutViewModel = viewModel;
                FlyoutWindow = window;
                return true;
            }
            catch (Exception ex) when (IsCriticalFontLoadFailure(ex))
            {
                ErrorReporter.LogWarning(ex);
                OnCriticalFontLoadFailure();
                return false;
            }
            finally
            {
                _isFlyoutInitializing = false;
            }
        }

        private void OpenFlyout(InputType inputType)
        {
            if (EnsureFlyoutInitialized())
            {
                _flyoutViewModel.OpenFlyout(inputType);
            }
        }

        private void trayIconScrolled
'@)
    $appText = Replace-LazyFlyoutBlock $appText (@'
!Settings.UseGlobalMouseWheelHook || _flyoutViewModel.State == FlyoutViewState.Hidden
'@) (@'
!Settings.UseGlobalMouseWheelHook || _flyoutViewModel == null || _flyoutViewModel.State == FlyoutViewState.Hidden
'@)
    $appText = Replace-LazyFlyoutBlock $appText (@'
            CollectionViewModel.TrayPropertyChanged += () => _trayIcon.SetTooltip(CollectionViewModel.GetTrayToolTip());

        }
'@) (@'
            CollectionViewModel.TrayPropertyChanged += () => _trayIcon.SetTooltip(CollectionViewModel.GetTrayToolTip());
        }
'@)
}
Write-Text $appPath $appText

$appXamlPath = 'EarTrumpet/App.xaml'
$appXaml = Read-Text $appXamlPath
if (-not $appXaml.Contains('ShutdownMode="OnExplicitShutdown"')) {
    $appXaml = Replace-LazyFlyoutBlock $appXaml '             Startup="OnAppStartup">' '             Startup="OnAppStartup" ShutdownMode="OnExplicitShutdown">'
}
Write-Text $appXamlPath $appXaml
