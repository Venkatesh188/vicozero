//! Windows side: the key, microphone, overlay, tray icon and pasting.
use crate::engine;
use std::cell::{Cell, RefCell};
use std::ffi::c_void;
use std::ptr::{null, null_mut};
use std::sync::mpsc::{Receiver, Sender, TryRecvError, channel};
use std::time::{Duration, Instant};
use windows_sys::Win32::Foundation::*;
use windows_sys::Win32::Graphics::Gdi::*;
use windows_sys::Win32::Media::Audio::*;
use windows_sys::Win32::Media::{MMSYSERR_BADDEVICEID, MMSYSERR_NODRIVER};
use windows_sys::Win32::System::DataExchange::*;
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::System::Memory::*;
use windows_sys::Win32::System::Threading::CreateMutexW;
use windows_sys::Win32::UI::HiDpi::*;
use windows_sys::Win32::UI::Input::KeyboardAndMouse::*;
use windows_sys::Win32::UI::Shell::*;
use windows_sys::Win32::UI::WindowsAndMessaging::*;
use windows_sys::w;

/// The hold-to-talk key. Right Alt would clash with AltGr on many keyboards. Change it here if yours has no Right Ctrl.
const TALK_KEY: VIRTUAL_KEY = VK_RCONTROL;

// Messages from the speech thread. lparam is a Box<String>.
const MSG_READY: u32 = WM_APP;
const MSG_LIVE: u32 = WM_APP + 1;
const MSG_FINAL: u32 = WM_APP + 2;
const MSG_ERROR: u32 = WM_APP + 3;
const MSG_TRAY: u32 = WM_APP + 4;

const TIMER_KEYS: usize = 1;
const TIMER_HIDE: usize = 2;
const TIMER_RESTORE: usize = 3;

const MENU_COPY: usize = 1;
const MENU_QUIT: usize = 2;

const CF_UNICODETEXT: u32 = 13;

enum Command {
    Start,
    Finish,
    Cancel,
}

#[derive(Clone, Copy, PartialEq)]
enum State {
    Loading,
    Idle,
    /// The other key pressed while holding: wait for release before listening again.
    Ignoring,
    Recording,
    Finishing,
}

type Clipboard = Vec<(u32, Vec<u8>)>;

thread_local! { // All used on the window's thread only.
    static STATE: Cell<State> = const { Cell::new(State::Loading) };
    static STARTED: Cell<Option<Instant>> = const { Cell::new(None) };
    static OVERLAY: RefCell<String> = const { RefCell::new(String::new()) };
    static LAST: RefCell<String> = const { RefCell::new(String::new()) };
    static SAVED: RefCell<Option<(u32, Clipboard)>> = const { RefCell::new(None) };
    static SPEECH: RefCell<Option<Sender<Command>>> = const { RefCell::new(None) };
}

pub fn run() {
    unsafe {
        // Two copies would paste everything twice.
        CreateMutexW(null(), 0, w!("SayFeather.SingleInstance"));
        if GetLastError() == ERROR_ALREADY_EXISTS {
            MessageBoxW(null_mut(), w!("SayFeather is already running. Hold Right Ctrl and speak."), w!("SayFeather"), MB_OK);
            return;
        }
        SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);

        let instance = GetModuleHandleW(null());
        let class = WNDCLASSW {
            lpfnWndProc: Some(wndproc),
            hInstance: instance,
            lpszClassName: w!("SayFeather"),
            hCursor: LoadCursorW(null_mut(), IDC_ARROW),
            ..std::mem::zeroed()
        };
        RegisterClassW(&class);
        // One window: the overlay. It never takes focus or clicks, and it also receives our messages.
        let hwnd = CreateWindowExW(
            WS_EX_TOPMOST | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_LAYERED | WS_EX_TRANSPARENT,
            class.lpszClassName, w!("SayFeather"), WS_POPUP, 0, 0, 0, 0, null_mut(), null_mut(), instance, null(),
        );
        if hwnd.is_null() {
            MessageBoxW(null_mut(), w!("SayFeather could not create its window."), w!("SayFeather"), MB_ICONERROR);
            return;
        }
        SetLayeredWindowAttributes(hwnd, 0, 235, LWA_ALPHA);
        tray(hwnd, NIM_ADD);

        let (tx, rx) = channel();
        SPEECH.set(Some(tx));
        let target = hwnd as usize; // Raw handles can't cross threads; the number can.
        std::thread::spawn(move || speech_thread(target, rx));

        show(hwnd, "Loading the speech model…");
        // ponytail: polling the key every 15 ms. A keyboard hook is instant, but antivirus tools flag it as a keylogger.
        SetTimer(hwnd, TIMER_KEYS, 15, None);

        let mut msg = std::mem::zeroed();
        while GetMessageW(&mut msg, null_mut(), 0, 0) > 0 {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        tray(hwnd, NIM_DELETE);
    }
}

unsafe extern "system" fn wndproc(hwnd: HWND, msg: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    unsafe {
        match msg {
            WM_TIMER => match wparam {
                TIMER_KEYS => check_keys(hwnd),
                TIMER_HIDE => hide(hwnd),
                TIMER_RESTORE => {
                    KillTimer(hwnd, TIMER_RESTORE);
                    restore_clipboard(hwnd);
                }
                _ => {}
            },
            MSG_READY => {
                STATE.set(State::Idle);
                flash(hwnd, "SayFeather is ready. Hold Right Ctrl and speak.");
            }
            MSG_LIVE => {
                let text = take_text(lparam);
                if STATE.get() == State::Recording && !text.is_empty() {
                    show(hwnd, &text);
                }
            }
            MSG_FINAL => {
                let text = take_text(lparam);
                STATE.set(State::Idle);
                if text.is_empty() {
                    flash(hwnd, "Didn't catch that");
                } else {
                    hide(hwnd);
                    LAST.set(text.clone());
                    paste(hwnd, &text);
                }
            }
            MSG_ERROR => {
                let text = take_text(lparam);
                if STATE.get() == State::Loading { // Nothing works without the model.
                    hide(hwnd);
                    MessageBoxW(null_mut(), wide(&text).as_ptr(), w!("SayFeather"), MB_ICONERROR);
                    PostQuitMessage(1);
                } else {
                    STATE.set(State::Ignoring);
                    flash(hwnd, &text);
                }
            }
            MSG_TRAY if matches!(lparam as u32, WM_RBUTTONUP | WM_LBUTTONUP) => tray_menu(hwnd),
            WM_COMMAND => match wparam & 0xffff {
                MENU_COPY => {
                    let text = LAST.with_borrow(String::clone);
                    if !text.is_empty() {
                        SAVED.set(None); // You asked for this text: don't replace it.
                        write_clipboard(hwnd, &text_format(&text), false);
                    }
                }
                MENU_QUIT => { DestroyWindow(hwnd); }
                _ => {}
            },
            WM_PAINT => paint(hwnd),
            WM_DESTROY => PostQuitMessage(0),
            _ => return DefWindowProcW(hwnd, msg, wparam, lparam),
        }
        0
    }
}

// --- The key ---

fn check_keys(hwnd: HWND) {
    let pressed = |k: i32| unsafe { GetAsyncKeyState(k) } < 0; // Top bit: down right now.
    let held = pressed(TALK_KEY as i32);
    let elapsed = STARTED.get().map_or(Duration::ZERO, |t| t.elapsed());
    match STATE.get() {
        State::Idle if held => {
            STATE.set(State::Recording);
            STARTED.set(Some(Instant::now()));
            send(Command::Start);
        }
        State::Recording if !held => {
            if elapsed < Duration::from_millis(300) { // Accidental tap.
                cancel(hwnd, State::Idle);
            } else {
                STATE.set(State::Finishing);
                send(Command::Finish);
            }
        }
        State::Recording => {
            // Right Ctrl plus another key is a shortcut, not dictation. Starts at 8 to skip mouse buttons.
            let modifier = |k| k == TALK_KEY as i32 || k == VK_CONTROL as i32;
            if (8..=254).any(|k| !modifier(k) && pressed(k)) {
                cancel(hwnd, State::Ignoring);
            } else if elapsed > Duration::from_millis(200) && unsafe { IsWindowVisible(hwnd) } == 0 {
                show(hwnd, "Listening…"); // Not at once, so shortcuts don't make it flicker.
            }
        }
        State::Ignoring if !held => STATE.set(State::Idle),
        _ => {}
    }
}

fn cancel(hwnd: HWND, next: State) {
    send(Command::Cancel);
    STATE.set(next);
    hide(hwnd);
}

fn send(c: Command) {
    SPEECH.with_borrow(|s| s.as_ref().map(|s| s.send(c)));
}

// --- Microphone and speech, on their own thread ---

fn speech_thread(target: usize, commands: Receiver<Command>) {
    let post = |msg: u32, text: String| unsafe {
        let p = Box::into_raw(Box::new(text));
        if PostMessageW(target as HWND, msg, 0, p as LPARAM) == 0 {
            drop(Box::from_raw(p)); // The window is gone.
        }
    };
    let models = match engine::load() {
        Ok(m) => m,
        Err(e) => return post(MSG_ERROR, e),
    };
    post(MSG_READY, String::new());

    while let Ok(command) = commands.recv() {
        if !matches!(command, Command::Start) {
            continue; // Finish or Cancel after the recording already failed.
        }
        let started = engine::Dictation::new(&models).and_then(|d| Ok((d, Microphone::open()?)));
        let (mut dictation, mut mic) = match started {
            Ok(x) => x,
            Err(e) => {
                post(MSG_ERROR, e);
                continue;
            }
        };
        loop {
            let pcm = mic.read();
            if !pcm.is_empty() {
                post(MSG_LIVE, dictation.feed(&pcm));
            }
            match commands.try_recv() {
                Ok(Command::Finish) => {
                    std::thread::sleep(Duration::from_millis(100)); // People let go on the last syllable.
                    dictation.feed(&mic.stop());
                    post(MSG_FINAL, dictation.finish());
                    break;
                }
                Ok(Command::Cancel) | Err(TryRecvError::Disconnected) => break,
                Ok(Command::Start) | Err(TryRecvError::Empty) => std::thread::sleep(Duration::from_millis(10)),
            }
        }
    }
}

const BUFFER_SAMPLES: usize = 1600; // 0.1 s
const BUFFERS: usize = 50; // 5 s of slack in case recognition falls behind.

/// The default microphone at 16 kHz mono. Windows does the resampling.
struct Microphone {
    handle: HWAVEIN,
    headers: Vec<WAVEHDR>, // Windows keeps pointers into both: never resize them.
    audio: Vec<i16>,
    next: usize,
}

impl Microphone {
    fn open() -> Result<Self, String> {
        let format = WAVEFORMATEX {
            wFormatTag: WAVE_FORMAT_PCM as u16,
            nChannels: 1,
            nSamplesPerSec: 16_000,
            nAvgBytesPerSec: 32_000,
            nBlockAlign: 2,
            wBitsPerSample: 16,
            cbSize: 0,
        };
        let fail = |code: u32| match code {
            0 => Ok(()),
            MMSYSERR_BADDEVICEID | MMSYSERR_NODRIVER => Err("No microphone found".to_string()),
            _ => Err(format!("Microphone error {code}. Check Settings > Privacy & security > Microphone.")),
        };
        unsafe {
            let mut handle = null_mut();
            fail(waveInOpen(&mut handle, WAVE_MAPPER, &format, 0, 0, CALLBACK_NULL))?;
            let mut mic = Microphone {
                handle,
                headers: vec![std::mem::zeroed(); BUFFERS],
                audio: vec![0; BUFFERS * BUFFER_SAMPLES],
                next: 0,
            }; // From here on, Drop closes the device.
            for i in 0..BUFFERS {
                mic.headers[i].lpData = mic.audio.as_mut_ptr().add(i * BUFFER_SAMPLES) as *mut u8;
                mic.headers[i].dwBufferLength = (BUFFER_SAMPLES * 2) as u32;
                fail(waveInPrepareHeader(handle, &mut mic.headers[i], size_of::<WAVEHDR>() as u32))?;
                fail(waveInAddBuffer(handle, &mut mic.headers[i], size_of::<WAVEHDR>() as u32))?;
            }
            fail(waveInStart(handle))?;
            Ok(mic)
        }
    }

    /// Takes finished buffers in order. `reuse` hands them back to Windows for more audio.
    fn drain(&mut self, reuse: bool) -> Vec<i16> {
        let mut out = vec![];
        for _ in 0..BUFFERS {
            let header = &raw mut self.headers[self.next];
            unsafe {
                if (&raw const (*header).dwFlags).read_volatile() & WHDR_DONE == 0 {
                    break;
                }
                let samples = (*header).dwBytesRecorded as usize / 2;
                let from = self.next * BUFFER_SAMPLES;
                out.extend_from_slice(&self.audio[from..from + samples.min(BUFFER_SAMPLES)]);
                if reuse {
                    waveInAddBuffer(self.handle, header, size_of::<WAVEHDR>() as u32);
                }
            }
            self.next = (self.next + 1) % BUFFERS;
        }
        out
    }

    fn read(&mut self) -> Vec<i16> {
        self.drain(true)
    }

    /// Stops and returns everything left, including the half-filled buffer.
    fn stop(&mut self) -> Vec<i16> {
        unsafe { waveInReset(self.handle) };
        self.drain(false)
    }
}

impl Drop for Microphone {
    fn drop(&mut self) {
        unsafe {
            waveInReset(self.handle); // Windows lets go of every buffer before they're freed.
            for h in &mut self.headers {
                waveInUnprepareHeader(self.handle, h, size_of::<WAVEHDR>() as u32);
            }
            waveInClose(self.handle);
        }
    }
}

// --- Pasting ---

/// Pastes through the clipboard (works in nearly every app), then puts the old clipboard back.
fn paste(hwnd: HWND, text: &str) {
    // A second dictation right after the first: what's saved is still the user's own clipboard.
    let pending = SAVED.take().filter(|(seq, _)| *seq == unsafe { GetClipboardSequenceNumber() });
    let saved = pending.map(|(_, c)| c).or_else(|| read_clipboard(hwnd));
    if !write_clipboard(hwnd, &text_format(text), true) {
        return flash(hwnd, "Another app is using the clipboard. Try again.");
    }
    unsafe {
        if let Some(saved) = saved {
            SAVED.set(Some((GetClipboardSequenceNumber(), saved)));
        }
        let key = |vk: VIRTUAL_KEY, flags| INPUT {
            r#type: INPUT_KEYBOARD,
            Anonymous: INPUT_0 { ki: KEYBDINPUT { wVk: vk, wScan: 0, dwFlags: flags, time: 0, dwExtraInfo: 0 } },
        };
        let keys = [key(VK_CONTROL, 0), key(VK_V, 0), key(VK_V, KEYEVENTF_KEYUP), key(VK_CONTROL, KEYEVENTF_KEYUP)];
        SendInput(keys.len() as u32, keys.as_ptr(), size_of::<INPUT>() as i32);
        // ponytail: fixed delay, since Windows doesn't say when a paste was read. Raise it if a slow app pastes old text.
        SetTimer(hwnd, TIMER_RESTORE, 600, None);
    }
}

fn restore_clipboard(hwnd: HWND) {
    if let Some((seq, saved)) = SAVED.take() {
        if seq == unsafe { GetClipboardSequenceNumber() } { // Else you copied something meanwhile: keep that.
            write_clipboard(hwnd, &saved, true);
        }
    }
}

fn open_clipboard(hwnd: HWND) -> bool {
    // Another app may hold it for a moment.
    (0..10).any(|i| {
        if i > 0 { std::thread::sleep(Duration::from_millis(10)) }
        unsafe { OpenClipboard(hwnd) != 0 }
    })
}

/// Copies what's on the clipboard: text, images, files and rich text. None if it can't be read.
fn read_clipboard(hwnd: HWND) -> Option<Clipboard> {
    if !open_clipboard(hwnd) {
        return None;
    }
    let mut saved = vec![];
    unsafe {
        let mut format = 0;
        loop {
            format = EnumClipboardFormats(format);
            if format == 0 { break }
            // Only memory blocks can be copied as bytes. The rest are graphics handles or private to their app;
            // Windows rebuilds bitmaps from the CF_DIB copy.
            if matches!(format, 2 | 3 | 9 | 14 | 0x80..=0x8e | 0x200..=0x3ff) { continue }
            let handle = GetClipboardData(format);
            if handle.is_null() { continue }
            let p = GlobalLock(handle);
            if p.is_null() { continue }
            saved.push((format, std::slice::from_raw_parts(p as *const u8, GlobalSize(handle)).to_vec()));
            GlobalUnlock(handle);
        }
        CloseClipboard();
    }
    Some(saved)
}

/// `private`: keep it out of Windows clipboard history and cloud sync.
fn write_clipboard(hwnd: HWND, data: &Clipboard, private: bool) -> bool {
    if !open_clipboard(hwnd) {
        return false;
    }
    unsafe {
        EmptyClipboard();
        let mut ok = true;
        for (format, bytes) in data {
            ok &= put(*format, bytes);
        }
        if private {
            put(RegisterClipboardFormatW(w!("ExcludeClipboardContentFromMonitorProcessing")), &[0]);
        }
        CloseClipboard();
        ok
    }
}

unsafe fn put(format: u32, bytes: &[u8]) -> bool {
    unsafe {
        let memory = GlobalAlloc(GMEM_MOVEABLE, bytes.len().max(1));
        if memory.is_null() { return false }
        let p = GlobalLock(memory);
        if p.is_null() { GlobalFree(memory); return false }
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), p as *mut u8, bytes.len());
        GlobalUnlock(memory);
        let ok = !SetClipboardData(format, memory).is_null(); // On success Windows owns the memory.
        if !ok { GlobalFree(memory); }
        ok
    }
}

fn text_format(text: &str) -> Clipboard {
    let utf16 = wide(&text.replace('\n', "\r\n"));
    vec![(CF_UNICODETEXT, utf16.iter().flat_map(|c| c.to_le_bytes()).collect())]
}

// --- Overlay ---

fn show(hwnd: HWND, text: &str) {
    let skip = text.chars().count().saturating_sub(120); // Newest words matter most.
    let tail: String = text.chars().skip(skip).collect();
    OVERLAY.set(if skip > 0 { format!("…{tail}") } else { tail });
    unsafe {
        KillTimer(hwnd, TIMER_HIDE);
        if IsWindowVisible(hwnd) == 0 {
            // ponytail: main screen only. Use MonitorFromWindow(GetForegroundWindow()) to follow the active one.
            let mut area: RECT = std::mem::zeroed();
            SystemParametersInfoW(SPI_GETWORKAREA, 0, &mut area as *mut RECT as *mut c_void, 0);
            let scale = |n: i32| n * GetDpiForSystem() as i32 / 96;
            let (width, height) = (scale(560), scale(72));
            let x = (area.left + area.right - width) / 2;
            SetWindowPos(hwnd, HWND_TOPMOST, x, area.bottom - height - scale(40), width, height, SWP_NOACTIVATE | SWP_SHOWWINDOW);
            SetWindowRgn(hwnd, CreateRoundRectRgn(0, 0, width, height, scale(28), scale(28)), 0);
        }
        InvalidateRect(hwnd, null(), 1);
    }
}

fn hide(hwnd: HWND) {
    unsafe {
        KillTimer(hwnd, TIMER_HIDE);
        ShowWindow(hwnd, SW_HIDE);
    }
}

fn flash(hwnd: HWND, text: &str) {
    show(hwnd, text);
    unsafe { SetTimer(hwnd, TIMER_HIDE, 2500, None) };
}

fn paint(hwnd: HWND) {
    unsafe {
        let mut ps = std::mem::zeroed();
        let dc = BeginPaint(hwnd, &mut ps);
        let mut area = std::mem::zeroed();
        GetClientRect(hwnd, &mut area);
        let background = CreateSolidBrush(0x00202020);
        FillRect(dc, &area, background);
        DeleteObject(background);

        let scale = |n: i32| n * GetDpiForSystem() as i32 / 96;
        let font = CreateFontW(-scale(16), 0, 0, 0, FW_NORMAL as i32, 0, 0, 0, DEFAULT_CHARSET as u32, 0, 0,
                               CLEARTYPE_QUALITY as u32, 0, w!("Segoe UI"));
        let old = SelectObject(dc, font);
        SetTextColor(dc, 0x00ffffff);
        SetBkMode(dc, TRANSPARENT as i32);
        let text = wide(&OVERLAY.with_borrow(String::clone));
        let flags = DT_CENTER | DT_WORDBREAK | DT_NOPREFIX;
        InflateRect(&mut area, -scale(18), -scale(10));
        let mut size = area;
        DrawTextW(dc, text.as_ptr(), -1, &mut size, flags | DT_CALCRECT);
        area.top += ((area.bottom - area.top) - (size.bottom - size.top)).max(0) / 2;
        DrawTextW(dc, text.as_ptr(), -1, &mut area, flags);
        SelectObject(dc, old);
        DeleteObject(font);
        EndPaint(hwnd, &ps);
    }
}

// --- Tray icon ---

fn tray(hwnd: HWND, action: NOTIFY_ICON_MESSAGE) {
    unsafe {
        let mut data: NOTIFYICONDATAW = std::mem::zeroed();
        data.cbSize = size_of::<NOTIFYICONDATAW>() as u32;
        data.hWnd = hwnd;
        data.uID = 1;
        data.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
        data.uCallbackMessage = MSG_TRAY;
        data.hIcon = LoadIconW(null_mut(), IDI_APPLICATION);
        for (to, from) in data.szTip.iter_mut().zip(wide("SayFeather: hold Right Ctrl and speak")) {
            *to = from;
        }
        Shell_NotifyIconW(action, &data);
    }
}

fn tray_menu(hwnd: HWND) {
    unsafe {
        let menu = CreatePopupMenu();
        AppendMenuW(menu, MF_STRING, MENU_COPY, w!("Copy last dictation"));
        AppendMenuW(menu, MF_STRING, MENU_QUIT, w!("Quit SayFeather"));
        let mut at = std::mem::zeroed();
        GetCursorPos(&mut at);
        SetForegroundWindow(hwnd); // Without this the menu stays open when you click elsewhere.
        TrackPopupMenu(menu, TPM_RIGHTBUTTON, at.x, at.y, 0, hwnd, null());
        DestroyMenu(menu);
    }
}

fn take_text(lparam: LPARAM) -> String {
    unsafe { *Box::from_raw(lparam as *mut String) }
}

fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain([0]).collect()
}
