import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

typedef _GetDiskFreeSpaceExC = Int32 Function(
  Pointer<Utf16>,
  Pointer<Uint64>,
  Pointer<Uint64>,
  Pointer<Uint64>,
);
typedef _GetDiskFreeSpaceExDart = int Function(
  Pointer<Utf16>,
  Pointer<Uint64>,
  Pointer<Uint64>,
  Pointer<Uint64>,
);
typedef _StatvfsC = Int32 Function(Pointer<Utf8>, Pointer<Uint8>);
typedef _StatvfsDart = int Function(Pointer<Utf8>, Pointer<Uint8>);

/// Bytes available to this user on the volume holding [directory], or
/// null if it cannot be determined (callers then skip the check).
///
/// Supports Windows and 64-bit Linux. Android uses a platform channel.
int? freeBytesOf(String directory) {
  try {
    if (Platform.isWindows) return _windows(directory);
    if (Platform.isLinux && sizeOf<IntPtr>() == 8) return _linux64(directory);
  } catch (_) {
    // Fall through: unknown.
  }
  return null;
}

int? _windows(String directory) {
  final fn = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<_GetDiskFreeSpaceExC, _GetDiskFreeSpaceExDart>(
        'GetDiskFreeSpaceExW',
      );
  final path = directory.toNativeUtf16();
  final available = calloc<Uint64>();
  try {
    final ok = fn(path, available, nullptr, nullptr);
    return ok != 0 ? available.value : null;
  } finally {
    calloc.free(path);
    calloc.free(available);
  }
}

int? _linux64(String directory) {
  final fn = DynamicLibrary.process().lookupFunction<_StatvfsC, _StatvfsDart>(
    'statvfs',
  );
  final path = directory.toNativeUtf8();
  // struct statvfs is 112 bytes on 64-bit glibc; over-allocate.
  final buf = calloc<Uint8>(512);
  try {
    if (fn(path, buf) != 0) return null;
    final fields = buf.cast<Uint64>();
    final bsize = fields[0];
    final frsize = fields[1];
    final bavail = fields[4];
    return bavail * (frsize != 0 ? frsize : bsize);
  } finally {
    calloc.free(path);
    calloc.free(buf);
  }
}
