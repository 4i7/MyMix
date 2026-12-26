// Use the production editor, settings, serializer and shortcut manager; replace only
// keyboard/focus, the hidden Win32 window, the native API and persistent-storage boundaries.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.Windows.Forms;
using EarTrumpet;
using EarTrumpet.DataModel.Storage;
using EarTrumpet.Interop;
using EarTrumpet.Interop.Helpers;
using EarTrumpet.UI.ViewModels;
using Input = System.Windows.Input;

namespace System.Windows
{
    public class RoutedEventArgs : EventArgs { }
}

namespace System.Windows.Input
{
    public enum Key
    {
        System, Tab, Escape, Back, LeftCtrl, RightCtrl, LeftShift, RightShift,
        LeftAlt, RightAlt, LWin, RWin, CapsLock, A, B
    }
    public class KeyEventArgs : EventArgs
    {
        public Key Key { get; set; }
        public Key SystemKey { get; set; }
        public bool Handled { get; set; }
    }
    public static class Keyboard
    {
        public static bool IsKeyDown(Key key) { return key == Key.LeftCtrl; }
    }
    public static class KeyInterop
    {
        public static int VirtualKeyFromKey(Key key)
        {
            if (key == Key.A) return (int)Keys.A;
            if (key == Key.B) return (int)Keys.B;
            throw new InvalidOperationException("Unexpected test key");
        }
    }
}

namespace EarTrumpet.Interop.Helpers
{
    public class Win32Window
    {
        public IntPtr Handle { get { return IntPtr.Zero; } }
        private static Action<Message> _callback;
        public void Initialize(Action<Message> callback) { _callback = callback; }
        public static void SendHotkey(Keys key)
        {
            _callback(Message.Create(IntPtr.Zero, User32.WM_HOTKEY, IntPtr.Zero, new IntPtr(((int)key << 16) | 2)));
        }
    }
}

namespace EarTrumpet.Interop
{
    public static class User32
    {
        public const int WM_HOTKEY = 0x0312;
        public struct WINDOWPLACEMENT { public int length; }
        public static readonly Dictionary<int, uint> Registrations = new Dictionary<int, uint>();
        public static bool RegisterHotKey(IntPtr window, int id, uint modifiers, uint key)
        {
            if (modifiers != 2u) throw new InvalidOperationException("Incorrect modifier for test shortcut");
            Registrations[id] = key;
            return true;
        }
        public static bool UnregisterHotKey(IntPtr window, int id) { return Registrations.Remove(id); }
    }
}

namespace EarTrumpet.DataModel.Storage
{
    public static class StorageFactory
    {
        public static readonly TestBag Bag = new TestBag();
        public static ISettingsBag GetSettings() { return Bag; }
    }
    public sealed class TestBag : ISettingsBag
    {
        private readonly Dictionary<string, string> _xml = new Dictionary<string, string>();
        public string Namespace { get { return ""; } }
        public int Writes { get; private set; }
        public event EventHandler<string> SettingChanged;
        public bool HasKey(string key) { return _xml.ContainsKey(key); }
        public T Get<T>(string key, T defaultValue)
        {
            string xml;
            return _xml.TryGetValue(key, out xml) ? Serializer.FromString<T>(xml) : defaultValue;
        }
        public void Set<T>(string key, T value)
        {
            _xml[key] = Serializer.ToString(key, value);
            Writes++;
            if (SettingChanged != null) SettingChanged(this, key);
        }
    }
}

public static class HotkeyEditingHarness
{
    private static void Check(bool ok, string message)
    {
        if (!ok) throw new Exception(message);
    }
    private static HotkeyData Shortcut(Keys key)
    {
        return new HotkeyData { Key = key, Modifiers = Keys.Control };
    }
    private static void Edit(HotkeyViewModel editor, Input.Key key)
    {
        var args = new Input.KeyEventArgs { Key = key };
        editor.OnPreviewKeyDown(null, args);
        Check(args.Handled, "Editing key was not handled");
    }
    private static void Focus(HotkeyViewModel editor) { editor.OnGotFocus(null, new System.Windows.RoutedEventArgs()); }
    private static void Blur(HotkeyViewModel editor) { editor.OnLostFocus(null, new System.Windows.RoutedEventArgs()); }
    private static void ExpectRegistration(Keys key)
    {
        if (key == Keys.None) Check(User32.Registrations.Count == 0, "Expected no native registrations");
        else Check(User32.Registrations.Count == 1 && User32.Registrations.ContainsValue((uint)key), "Incorrect native registration");
    }
    private static void ExpectSetting(AppSettings settings, Keys key, int writes)
    {
        var actual = settings.FlyoutHotkey;
        Check(actual.Key == key && actual.Modifiers == (key == Keys.None ? Keys.None : Keys.Control), "Unexpected committed shortcut");
        Check(StorageFactory.Bag.Writes == writes, "Unexpected persistence write count");
        if (writes > 0)
        {
            var persisted = StorageFactory.Bag.Get("Hotkey", new HotkeyData());
            Check(actual.Equals(persisted), "XML persistence round trip changed shortcut");
        }
        ExpectRegistration(key);
    }
    private static void RunEditing()
    {
        var settings = new AppSettings();
        settings.RegisterHotkeys();
        var fired = 0;
        settings.FlyoutHotkeyTyped += () => fired++;
        var editor = new HotkeyViewModel(settings.FlyoutHotkey, value => settings.FlyoutHotkey = value);
        try
        {
            Focus(editor);
            Edit(editor, Input.Key.A);
            // The original implementation already corrupts the committed value here.
            // Blur actually calls SetHotkey -> Unregister and throws KeyNotFoundException.
            Blur(editor);
        }
        catch (KeyNotFoundException)
        {
            throw new Exception("Empty -> A edit tried to unregister a mutated, unregistered key");
        }
        ExpectSetting(settings, Keys.A, 1);
        Win32Window.SendHotkey(Keys.A);
        Check(fired == 1, "Committed A shortcut no longer dispatches");
        Console.WriteLine("PASS empty -> A");

        Focus(editor);
        Blur(editor);
        ExpectSetting(settings, Keys.A, 1);
        Console.WriteLine("PASS no edit: no extra write");

        Focus(editor);
        Edit(editor, Input.Key.B);
        Check(settings.FlyoutHotkey.Equals(Shortcut(Keys.A)), "An in-flight edit changed the persisted value");
        Blur(editor);
        ExpectSetting(settings, Keys.B, 2);
        Win32Window.SendHotkey(Keys.A);
        Win32Window.SendHotkey(Keys.B);
        Check(fired == 2, "Only the newly committed B should dispatch");
        Console.WriteLine("PASS A -> B; no alias after previous save");

        Focus(editor);
        Edit(editor, Input.Key.B);
        Blur(editor);
        ExpectSetting(settings, Keys.B, 2);
        Console.WriteLine("PASS same value edit: no extra write");

        Focus(editor);
        Edit(editor, Input.Key.Back);
        Check(settings.FlyoutHotkey.Equals(Shortcut(Keys.B)), "Clearing edited committed value before save");
        Blur(editor);
        ExpectSetting(settings, Keys.None, 3);
        Win32Window.SendHotkey(Keys.B);
        Check(fired == 2, "Cleared shortcuts must not dispatch");
        Console.WriteLine("PASS clear: no stale registration or XML value");

        Focus(editor);
        Edit(editor, Input.Key.A);
        Blur(editor);
        ExpectSetting(settings, Keys.A, 4);
        Focus(editor);
        Edit(editor, Input.Key.Escape);
        Blur(editor);
        ExpectSetting(settings, Keys.None, 5);
        Console.WriteLine("PASS reassign and clear");
    }
    private static void RunEqualityAndRegistration()
    {
        var keyA = Shortcut(Keys.A);
        var duplicate = Shortcut(Keys.A);
        Check(keyA.Equals(duplicate) && keyA.GetHashCode() == duplicate.GetHashCode(), "Equal shortcuts disagree on hash");
        var legacy = Serializer.FromString<HotkeyData>("<HotkeyData><Modifiers>Control</Modifiers><Key>A</Key></HotkeyData>");
        Check(legacy.Equals(keyA), "Previously stored XML is no longer compatible");
        var culture = CultureInfo.CurrentCulture;
        var hash = keyA.GetHashCode();
        try
        {
            CultureInfo.CurrentCulture = CultureInfo.GetCultureInfo("ja-JP");
            Check(keyA.GetHashCode() == hash, "Changing the display language must not rehash shortcuts");
        }
        finally { CultureInfo.CurrentCulture = culture; }
        Check(!keyA.Equals(null) && !keyA.Equals("A") && !keyA.Equals(Shortcut(Keys.B)), "Equality should reject other values/types");
        var manager = HotkeyManager.Current;
        manager.Register(keyA);
        manager.Register(duplicate);
        ExpectRegistration(Keys.A);
        keyA.Key = Keys.B;
        manager.Pause();
        manager.Resume();
        ExpectRegistration(Keys.A);
        manager.Unregister(duplicate);
        ExpectRegistration(Keys.A);
        manager.Unregister(Shortcut(Keys.A));
        ExpectRegistration(Keys.None);
        Console.WriteLine("PASS dictionary keys owned by manager; duplicate registration refcounts unchanged");
    }
    public static int Main()
    {
        try { RunEditing(); RunEqualityAndRegistration(); return 0; }
        catch (Exception ex) { Console.Error.WriteLine(ex); return 1; }
    }
}
