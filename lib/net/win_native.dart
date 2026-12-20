import 'dart:ffi';

import 'package:ffi/ffi.dart';

typedef _GetBestInterfaceC = Uint32 Function(Uint32, Pointer<Uint32>);
typedef _GetBestInterfaceDart = int Function(int, Pointer<Uint32>);
typedef _SetFileAttributesC = Int32 Function(Pointer<Utf16>, Uint32);
typedef _SetFileAttributesDart = int Function(Pointer<Utf16>, int);

/// Windows only: index of the interface used to reach the internet
/// (route lookup; nothing is sent), or null.
int? windowsDefaultInterfaceIndex() {
  try {
    final fn = DynamicLibrary.open('iphlpapi.dll')
        .lookupFunction<_GetBestInterfaceC, _GetBestInterfaceDart>(
          'GetBestInterface',
        );
    final index = calloc<Uint32>();
    try {
      // 1.1.1.1 is the same in either byte order.
      return fn(0x01010101, index) == 0 ? index.value : null;
    } finally {
      calloc.free(index);
    }
  } catch (_) {
    return null;
  }
}

/// Windows only: marks a file or folder hidden. Best effort.
void windowsHide(String path) {
  try {
    final fn = DynamicLibrary.open('kernel32.dll')
        .lookupFunction<_SetFileAttributesC, _SetFileAttributesDart>(
          'SetFileAttributesW',
        );
    final p = path.toNativeUtf16();
    try {
      fn(p, 0x2 /* FILE_ATTRIBUTE_HIDDEN */);
    } finally {
      calloc.free(p);
    }
  } catch (_) {
    // Cosmetic only.
  }
}
