import ctypes, sys, time
u = ctypes.windll.user32
mode = sys.argv[1] if len(sys.argv) > 1 else 'scan'
delay = float(sys.argv[2]) if len(sys.argv) > 2 else 0.0
time.sleep(delay)

if mode == 'scan':
    # SendInput scancode 0x29
    sys.path.insert(0, r'C:\WoWScript\SophieScript2Reader')
    import ss2reader as r
    r._key_event(0x29); time.sleep(0.08); r._key_event(0x29, True)
elif mode == 'vk':
    VK = 0xC0  # VK_OEM_3 (`~)
    u.keybd_event(VK, 0, 0, 0); time.sleep(0.08); u.keybd_event(VK, 0, 2, 0)
elif mode == 'scanmap':
    # keybd_event with scan code
    u.keybd_event(0, 0x29, 0x0008, 0); time.sleep(0.08); u.keybd_event(0, 0x29, 0x0008 | 0x0002, 0)
elif mode == 'esc':
    u.keybd_event(0x1B, 0, 0, 0); time.sleep(0.08); u.keybd_event(0x1B, 0, 2, 0)
print('sent', mode, time.strftime('%H:%M:%S'))
