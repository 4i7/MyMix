// Compile against the built MyMix.exe. Only unique test-prefixed values are written.
using EarTrumpet.DataModel.Storage;
using EarTrumpet.Interop.Helpers;
using Microsoft.Win32;
using System;

public static class SettingsRecovery
{
    private static int failed;

    private static void Check(string name, Func<bool> test)
    {
        try
        {
            if (!test()) throw new Exception("Unexpected result");
            Console.WriteLine("PASS " + name);
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine("FAIL " + name + ": " + ex.GetType().Name);
            failed++;
        }
    }

    public static int Main()
    {
        string prefix = "SettingsRecovery." + Guid.NewGuid().ToString("N");
        ISettingsBag bag = StorageFactory.GetSettings(prefix);
        string[] keys = { "Bad", "WrongRoot", "WrongType", "NilHotkey", "Valid", "Raw", "LegacyNull", "Nullable" };

        const string testRoot = @"Software\MyMix";
        try
        {
            using (var reg = Registry.CurrentUser.CreateSubKey(testRoot))
            {
                reg.SetValue(bag.Namespace + "Bad", "<boolean>");
                reg.SetValue(bag.Namespace + "WrongRoot", "<boolean>true</boolean>");
                reg.SetValue(bag.Namespace + "WrongType", 123, RegistryValueKind.DWord);
            }
            bag.Set<HotkeyData>("NilHotkey", null);
            bag.Set("Valid", 6);
            bag.Set("Raw", "<raw>");
            bag.Set<string>("LegacyNull", null);
            bag.Set<int?>("Nullable", null);

            int notifications = 0;
            bag.SettingChanged += delegate { notifications++; };
            var hotkey = new HotkeyData();
            Check("malformed XML uses this key's fallback", () => bag.Get("Bad", true));
            Check("wrong XML root uses this key's fallback", () => bag.Get("WrongRoot", 2) == 2);
            Check("wrong registry kind uses fallback", () => bag.Get("WrongType", 2) == 2);
            Check("nil hotkey does not reach the consumer", () => Object.ReferenceEquals(bag.Get("NilHotkey", hotkey), hotkey));
            Check("neighboring valid setting survives", () => bag.Get("Valid", 2) == 6);
            Check("missing key uses fallback", () => bag.Get("Missing", 7) == 7);
            Check("raw string is unchanged", () => bag.Get("Raw", "") == "<raw>");
            Check("legacy null string survives", () => bag.Get<string>("LegacyNull", null) == null);
            Check("valid nullable null survives", () => bag.Get<int?>("Nullable", null) == null);
            using (var reg = Registry.CurrentUser.OpenSubKey(testRoot, false))
            {
                Check("reading does not repair or overwrite data", () =>
                    Object.Equals(reg.GetValue(bag.Namespace + "Bad"), "<boolean>") &&
                    Object.Equals(reg.GetValue(bag.Namespace + "WrongRoot"), "<boolean>true</boolean>") &&
                    notifications == 0);
            }
        }
        finally
        {
            using (var reg = Registry.CurrentUser.OpenSubKey(testRoot, true))
            {
                if (reg != null) foreach (string key in keys) reg.DeleteValue(bag.Namespace + key, false);
            }
        }
        return failed == 0 ? 0 : 1;
    }
}
