// Test-only partial class appended to a disposable pinned App.xaml.cs by
// Test-LazyFlyoutWindowsProof.ps1. Never compiled into the release project.
namespace EarTrumpet
{
    public partial class App
    {
        private string _proofPath;
        private string _proofMode;
        private HotkeyData _proofHotkey;

        private void StartLazyWindowProof()
        {
            _proofPath = Environment.GetEnvironmentVariable("MYMIX_LAZY_PROOF_OUTPUT");
            _proofMode = Environment.GetEnvironmentVariable("MYMIX_LAZY_PROOF_MODE");
            if (string.IsNullOrEmpty(_proofPath) || (_proofMode != "eager" && _proofMode != "lazy" && _proofMode != "settings"))
                throw new InvalidOperationException("Invalid test-only proof environment.");
            System.IO.File.WriteAllText(_proofPath,
                "Phase\tElapsedMs\tOperationMs\tPrivateBytes\tWorkingSetBytes\tHandles\tInitialized\tVisible\tState\tWindows\tDevices\tApps\tNoteBase64\n");
            try
            {
                Exit += (_, e) => ProofMark("exit_event", e.ApplicationExitCode);
                ProofRequire(FlyoutWindow == null && _flyoutViewModel == null, "Flyout was already initialized at startup.");
                ProofMark("startup_complete");
                if (_proofMode == "eager")
                {
                    var timer = Stopwatch.StartNew();
                    ProofRequire(EnsureFlyoutInitialized(), "Eager control initialization failed.");
                    ProofMark("eager_initialized", timer.ElapsedMilliseconds);
                }
                Dispatcher.BeginInvoke(DispatcherPriority.ApplicationIdle, new Action(RunLazyWindowProof));
            }
            catch (Exception e) { ProofFail(e); }
        }

        private async void RunLazyWindowProof()
        {
            try
            {
                ProofRequire(Dispatcher.CheckAccess(), "Proof left the WPF dispatcher.");
                if (_proofMode == "settings")
                {
                    await ProofTemporarySettings();
                }
                else
                {
                    ProofRequire(_proofMode == "lazy" ? FlyoutWindow == null : ProofHidden(), "Unexpected initial flyout state.");
                    // Observe tray-only memory before setting a probe-specific hotkey.
                    // The raw samples remain available even if native registration fails.
                    await ProofSamples("pre_first_open");
                    // Both modes use the real settings/registration route, with a fresh
                    // registry namespace and the same unusual shortcut on the test VM.
                    _proofHotkey = new HotkeyData
                    {
                        Key = System.Windows.Forms.Keys.F8,
                        Modifiers = System.Windows.Forms.Keys.Control | System.Windows.Forms.Keys.Shift | System.Windows.Forms.Keys.Alt
                    };
                    Settings.FlyoutHotkey = _proofHotkey;
                    ProofRequire(ProofRegistration() != null, "Native test hotkey registration was rejected.");
                    await ProofToggle("first_open", true);
                    var firstWindow = FlyoutWindow;
                    await ProofToggle("first_close", false);
                    await ProofToggle("reopen", true);
                    ProofRequire(ReferenceEquals(firstWindow, FlyoutWindow), "Reopen created a different flyout window.");
                    await ProofToggle("reclose", false);
                    await ProofSamples("post_close");
                    ProofRequire(ProofHidden(), "Flyout did not remain hidden after close.");
                }
                ProofMark("explicit_shutdown_requested");
                Shutdown(0);
            }
            catch (Exception e) { ProofFail(e); }
        }

        private bool ProofOpen() => FlyoutWindow != null && _flyoutViewModel != null &&
            FlyoutWindow.IsVisible && _flyoutViewModel.State == FlyoutViewState.Open;

        private bool ProofHidden() => FlyoutWindow != null && _flyoutViewModel != null &&
            !FlyoutWindow.IsVisible && _flyoutViewModel.State == FlyoutViewState.Hidden;

        private async System.Threading.Tasks.Task ProofToggle(string phase, bool open)
        {
            ProofMark(phase + "_requested");
            var timer = Stopwatch.StartNew();
            var registration = ProofRegistration();
            ProofRequire(registration != null, "Native test hotkey was not registered.");
            // Deliver a real WM_HOTKEY to THIS process's native window, not a
            // physical keyboard event or a message to another application.
            var lparam = new IntPtr(((int)_proofHotkey.Key << 16) | (int)_proofHotkey.GetInteropModifiers());
            User32.SendMessage(registration.Item1, User32.WM_HOTKEY, new IntPtr(registration.Item2), lparam);
            await ProofWait(open ? (Func<bool>)ProofOpen : ProofHidden, phase);
            ProofMark(phase, timer.ElapsedMilliseconds);
        }

        private Tuple<IntPtr, int> ProofRegistration()
        {
            const System.Reflection.BindingFlags privateInstance = System.Reflection.BindingFlags.NonPublic | System.Reflection.BindingFlags.Instance;
            var manager = HotkeyManager.Current;
            var managerType = typeof(HotkeyManager);
            var map = (System.Collections.IDictionary)managerType.GetField("_data", privateInstance).GetValue(manager);
            var entry = map[_proofHotkey];
            if (entry == null || !(bool)entry.GetType().GetField("IsRegistered").GetValue(entry)) return null;
            var window = (Win32Window)managerType.GetField("_window", privateInstance).GetValue(manager);
            return Tuple.Create(window.Handle, (int)entry.GetType().GetField("Id").GetValue(entry));
        }

        private async System.Threading.Tasks.Task ProofTemporarySettings()
        {
            ProofRequire(FlyoutWindow == null && Windows.Count == 0, "Settings-only proof did not start without windows.");
            _settingsWindow.OpenOrBringToFront();
            var window = Windows.OfType<SettingsWindow>().Single();
            await ProofWait(() => window.IsVisible && new WindowInteropHelper(window).Handle != IntPtr.Zero, "settings_open");
            ProofMark("settings_open");
            await System.Threading.Tasks.Task.Delay(350); // Allow the real settings entrance animation to settle.
            window.Close();
            // If closing the only Window erroneously stops the application, this
            // continuation/marker will never happen (even if the process exits 0).
            await System.Threading.Tasks.Task.Delay(500);
            ProofRequire(!IsShuttingDown && !Dispatcher.HasShutdownStarted && Windows.Count == 0 && FlyoutWindow == null,
                "Closing settings did not leave the tray-only application alive.");
            ProofMark("settings_closed_alive");
        }

        private async System.Threading.Tasks.Task ProofWait(Func<bool> condition, string phase)
        {
            var timer = Stopwatch.StartNew();
            while (!condition())
            {
                ProofRequire(!IsShuttingDown && !Dispatcher.HasShutdownStarted && timer.ElapsedMilliseconds < 5000,
                    "Timed out awaiting WPF state for " + phase);
                await System.Threading.Tasks.Task.Delay(20);
            }
        }

        private async System.Threading.Tasks.Task ProofSamples(string phase)
        {
            await System.Threading.Tasks.Task.Delay(750);
            for (int i = 1; i <= 3; i++)
            {
                ProofRequire(Dispatcher.CheckAccess() &&
                    (phase == "post_close" || _proofMode == "eager" ? ProofHidden() :
                    FlyoutWindow == null && _flyoutViewModel == null && Windows.Count == 0),
                    "Unexpected flyout state during " + phase);
                ProofMark(phase + "_" + i);
                if (i != 3) await System.Threading.Tasks.Task.Delay(250);
            }
        }

        private void ProofRequire(bool condition, string message)
        {
            if (!condition) throw new InvalidOperationException(message);
        }

        private void ProofMark(string phase, long operationMs = -1, string note = "")
        {
            using (var process = Process.GetCurrentProcess())
            {
                process.Refresh();
                var fields = new object[] { phase, (long)Duration.TotalMilliseconds, operationMs,
                    process.PrivateMemorySize64, process.WorkingSet64, process.HandleCount,
                    FlyoutWindow != null, FlyoutWindow != null && FlyoutWindow.IsVisible,
                    _flyoutViewModel == null ? "None" : _flyoutViewModel.State.ToString(),
                    Windows.Count, CollectionViewModel.AllDevices.Count,
                    CollectionViewModel.AllDevices.Sum(device => device.Apps.Count),
                    Convert.ToBase64String(System.Text.Encoding.UTF8.GetBytes(note)) };
                // Append and close each row before the next check/native action. Raw evidence
                // remains available if a window operation hangs, exits early or crashes.
                System.IO.File.AppendAllText(_proofPath,
                    string.Join("\t", fields.Select(f => Convert.ToString(f, System.Globalization.CultureInfo.InvariantCulture))) + "\n");
            }
        }

        private void ProofFail(Exception error)
        {
            try { ProofMark("failure", -1, error.ToString()); }
            finally { Shutdown(91); }
        }
    }
}
