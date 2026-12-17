import struct, sys
F = sys.argv[1]
b = open(F, 'rb').read()
sz, hs = struct.unpack_from('<II', b, 0)
uoff = struct.unpack_from("<I", b, 24)[0]
usz = struct.unpack_from("<I", b, 20)[0]
print('file', len(b), 'ucode off', hex(uoff), 'size', hex(usz))
u = b[uoff:uoff + usz]
print('ucode[0:16]', u[:16].hex(), ' [0x100:0x120]', u[0x100:0x120].hex())
print('ucode tail', u[-0x110:-0x100].hex())
open(sys.argv[2], 'wb').write(u[0x100:usz - 0x100])
print('code bytes', hex(usz - 0x200))
