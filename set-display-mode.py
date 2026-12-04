"""set-display-mode.py W H [Hz]: sets the main display's desktop to WxH at Hz (default 240) and saves it, with the
scaling left to the display (DMDFO_DEFAULT): the monitor then gets a real WxH signal instead of the GPU
scaling it into the panel's native size (what Windows Settings does). For the Samsung G9 on auto size."""
import ctypes, sys
u = ctypes.windll.user32
class DM(ctypes.Structure):
    _fields_ = [('n', ctypes.c_wchar * 32), ('a', ctypes.c_ushort * 2), ('size', ctypes.c_ushort),
                ('extra', ctypes.c_ushort), ('fields', ctypes.c_ulong), ('posx', ctypes.c_long),
                ('posy', ctypes.c_long), ('orient', ctypes.c_ulong), ('fixed', ctypes.c_ulong),
                ('b', ctypes.c_short * 5), ('form', ctypes.c_wchar * 32), ('logpix', ctypes.c_ushort),
                ('bpp', ctypes.c_ulong), ('w', ctypes.c_ulong), ('h', ctypes.c_ulong), ('flags', ctypes.c_ulong),
                ('freq', ctypes.c_ulong), ('r', ctypes.c_ulong * 8)]
w, h = int(sys.argv[1]), int(sys.argv[2])
hz = int(sys.argv[3]) if len(sys.argv) > 3 else 240
d = DM(); d.size = ctypes.sizeof(DM)
u.EnumDisplaySettingsExW(None, -1, ctypes.byref(d), 0)
d.w, d.h, d.freq, d.fixed = w, h, hz, 0
d.fields = 0x80000 | 0x100000 | 0x400000 | 0x20000000  # width, height, frequency, fixed output
rc = u.ChangeDisplaySettingsExW(None, ctypes.byref(d), None, 0x1, None)  # CDS_UPDATEREGISTRY
if rc != 0:
    u.MessageBoxW(None, 'Could not set %dx%d at %d Hz (code %d).' % (w, h, hz, rc), 'Display mode', 0x10)
