// The test compiles the real collection/group sources against these deliberate
// substitutes. No WPF Dispatcher, Windows audio endpoint, or native callback
// registration is exercised; this is an ownership/list regression fixture.
using EarTrumpet.DataModel.Audio;
using EarTrumpet.DataModel.WindowsAudio.Internal;
using EarTrumpet.Interop.MMDeviceAPI;
using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.ComponentModel;
using System.Reflection;
using System.Windows.Threading;

namespace System.Windows.Threading
{
    internal sealed class Dispatcher
    {
        private readonly Queue<Action> _pending = new Queue<Action>();
        public void BeginInvoke(Action action) { _pending.Enqueue(action); }
        public void Drain()
        {
            while (_pending.Count != 0) _pending.Dequeue()();
        }
    }
}

namespace EarTrumpet.DataModel.WindowsAudio
{
    internal interface IAudioDeviceManagerWindowsAudio
    {
        void SetDefaultEndPoint(string id, int processId);
    }
}

namespace EarTrumpet.Extensions
{
    internal static class TestEnumerableExtensions
    {
        internal static HashSet<T> ToSet<T>(this IEnumerable<T> values)
        {
            return new HashSet<T>(values);
        }
    }
}

namespace EarTrumpet.Interop.MMDeviceAPI
{
    internal interface IAudioSessionControl { }
    internal interface IAudioSessionNotification
    {
        void OnSessionCreated(IAudioSessionControl session);
    }
    internal interface IAudioSessionEnumerator
    {
        int GetCount();
        IAudioSessionControl GetSession(int index);
    }
    internal interface IAudioSessionManager2
    {
        void RegisterSessionNotification(IAudioSessionNotification sink);
        void UnregisterSessionNotification(IAudioSessionNotification sink);
        IAudioSessionEnumerator GetSessionEnumerator();
    }
    internal interface IMMDevice
    {
        T Activate<T>();
        string GetId();
    }
}

namespace EarTrumpet.DataModel.WindowsAudio.Internal
{
    internal sealed class FakeControl : IAudioSessionControl
    {
        internal readonly string Id;
        internal AudioDeviceSession Stream;
        internal FakeControl(string id) { Id = id; }
    }

    internal sealed class AudioDeviceSession : IAudioDeviceSessionInternal
    {
        private PropertyChangedEventHandler _handlers;
        // Mirror the relevant current public-state projection, checked separately
        // against the real getter. A moved raw Expired session can reactivate.
        private bool _isMoved = true;
        private bool _isDisconnected;
        private SessionState _nativeState = SessionState.Inactive;
        internal AudioDeviceSession(IAudioDevice parent, IAudioSessionControl session, Dispatcher dispatcher)
        {
            Parent = parent;
            var control = (FakeControl)session;
            Id = control.Id;
            control.Stream = this;
        }
        public event PropertyChangedEventHandler PropertyChanged
        {
            add { _handlers += value; }
            remove { _handlers -= value; }
        }
        internal int SubscriberCount { get { return _handlers == null ? 0 : _handlers.GetInvocationList().Length; } }
        internal int MoveCalls { get; private set; }
        internal PropertyChangedEventHandler CaptureHandlers() { return _handlers; }
        internal void SetNativeState(SessionState state)
        {
            _nativeState = state;
            if (_isMoved && state == SessionState.Active) _isMoved = false;
            Raise(nameof(State));
        }
        internal void Disconnect()
        {
            _isDisconnected = true;
            Raise(nameof(State));
        }
        internal void Raise(string property)
        {
            var handler = _handlers;
            if (handler != null) handler(this, new PropertyChangedEventArgs(property));
        }
        internal void DeliverStaleState(PropertyChangedEventHandler captured)
        {
            captured(this, new PropertyChangedEventArgs(nameof(State)));
        }
        public IAudioDevice Parent { get; private set; }
        public string Id { get; private set; }
        public string DisplayName { get { return "Fixture"; } }
        public string ExeName { get { return "Fixture"; } }
        public string IconPath { get { return null; } }
        public bool IsDesktopApp { get { return true; } }
        public bool IsSystemSoundsSession { get { return false; } }
        public int ProcessId { get { return 1; } }
        public string AppId { get { return "FixtureApp"; } }
        public SessionState State
        {
            get { return _isDisconnected ? SessionState.Expired : _isMoved ? SessionState.Moved : _nativeState; }
        }
        public ObservableCollection<IAudioDeviceSession> Children { get { return null; } }
        public bool IsMuted { get; set; }
        public float Volume { get; set; }
        public float PeakValue1 { get { return 0; } }
        public Guid GroupingParam { get { return Guid.Empty; } }
        public void Hide() { _isMoved = true; Raise(nameof(State)); }
        public void UnHide() { _isMoved = false; Raise(nameof(State)); }
        public void MoveToDevice(string id, bool hide) { MoveCalls++; }
        public void UpdatePeakValueBackground() { }
    }

    internal sealed class FakeDevice : IAudioDevice
    {
        public event PropertyChangedEventHandler PropertyChanged { add { } remove { } }
        public string Id { get { return "test-device"; } }
        public bool IsMuted { get; set; }
        public float Volume { get; set; }
        public float PeakValue1 { get { return 0; } }
        public string DisplayName { get { return "DeviceFixture"; } }
        public string IconPath { get { return null; } }
        public IAudioDeviceManager Parent { get { return null; } }
        public ObservableCollection<IAudioDeviceSession> Groups { get; private set; } = new ObservableCollection<IAudioDeviceSession>();
    }

    internal sealed class FakeNativeManager : IAudioSessionManager2, IAudioSessionEnumerator, IMMDevice
    {
        internal IAudioSessionNotification Sink { get; private set; }
        internal int RegisterCalls { get; private set; }
        internal int UnregisterCalls { get; private set; }
        public T Activate<T>() { return (T)(object)this; }
        public string GetId() { return "test-native-device"; }
        public void RegisterSessionNotification(IAudioSessionNotification sink) { RegisterCalls++; Sink = sink; }
        public void UnregisterSessionNotification(IAudioSessionNotification sink) { UnregisterCalls++; }
        public IAudioSessionEnumerator GetSessionEnumerator() { return this; }
        public int GetCount() { return 0; }
        public IAudioSessionControl GetSession(int i) { throw new InvalidOperationException("Empty enumeration."); }
    }

    public static class MovedSessionExpiryFixture
    {
        private static void Require(bool condition, string message)
        {
            if (!condition) throw new InvalidOperationException(message);
        }

        private static List<IAudioDeviceSession> GetMoved(AudioDeviceSessionCollection collection)
        {
            var field = typeof(AudioDeviceSessionCollection).GetField("_movedSessions", BindingFlags.Instance | BindingFlags.NonPublic);
            return (List<IAudioDeviceSession>)field.GetValue(collection);
        }

        private static AudioDeviceSession CreateMoved(FakeNativeManager native, Dispatcher dispatcher, string id)
        {
            var control = new FakeControl(id);
            native.Sink.OnSessionCreated(control);
            dispatcher.Drain();
            Require(control.Stream != null, "Creation did not publish a moved stream.");
            return control.Stream;
        }

        public static void Run()
        {
            var parent = new FakeDevice();
            var native = new FakeNativeManager();
            var dispatcher = new Dispatcher();
            var collection = new AudioDeviceSessionCollection(parent, native, dispatcher);
            Require(native.RegisterCalls == 1 && native.UnregisterCalls == 0, "Fixture registration failed.");
            var moved = GetMoved(collection);

            var expired = CreateMoved(native, dispatcher, "expired");
            var survivor = CreateMoved(native, dispatcher, "survivor");
            Require(moved.Count == 2 && expired.SubscriberCount == 1 && survivor.SubscriberCount == 1, "Initial moved ownership failed.");
            expired.SetNativeState(SessionState.Inactive);
            expired.SetNativeState(SessionState.Expired);
            expired.Raise(nameof(expired.DisplayName));
            Require(expired.State == SessionState.Moved && moved.Count == 2 && expired.SubscriberCount == 1, "A hidden stream with potentially reversible native expiry was discarded.");

            var stale = expired.CaptureHandlers();
            expired.Disconnect();
            Require(!moved.Contains(expired) && moved.Contains(survivor) && moved.Count == 1, "Expired moved stream was retained or another stream was lost.");
            Require(expired.SubscriberCount == 0 && survivor.SubscriberCount == 1, "Terminal state did not release exactly the expired subscription.");
            collection.MoveHiddenAppsToDevice("FixtureApp", "target");
            Require(expired.MoveCalls == 0 && survivor.MoveCalls == 1, "A removed stream was eligible for hidden rerouting.");

            expired.DeliverStaleState(stale);
            Require(moved.Count == 1 && collection.Sessions.Count == 0 && expired.SubscriberCount == 0, "Stale callback recreated a discarded stream.");

            var staleActive = survivor.CaptureHandlers();
            survivor.SetNativeState(SessionState.Active);
            survivor.DeliverStaleState(staleActive);
            Require(moved.Count == 0 && collection.Sessions.Count == 1 && survivor.SubscriberCount == 2, "Active moved stream did not rejoin exactly once.");
            survivor.Disconnect();
            Require(collection.Sessions.Count == 0 && survivor.SubscriberCount == 0, "Visible stream expiry changed behavior.");

            for (int i = 0; i < 100; i++)
            {
                var churn = CreateMoved(native, dispatcher, "churn-" + i);
                churn.Disconnect();
                Require(moved.Count == 0 && churn.SubscriberCount == 0, "Moved-session churn accumulated ownership.");
            }
            Require(native.RegisterCalls == 1 && native.UnregisterCalls == 0, "Managed retirement changed native registration behavior.");
            GC.KeepAlive(parent);
            GC.KeepAlive(collection);
        }
    }
}
