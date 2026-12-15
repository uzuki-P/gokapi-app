import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

final class _DataBlob extends Struct {
  @Uint32()
  external int cbData;

  external Pointer<Uint8> pbData;
}

typedef _CryptProtectNative = Int32 Function(
  Pointer<_DataBlob> pDataIn,
  Pointer<Utf16> szDataDescr,
  Pointer<_DataBlob> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  Uint32 dwFlags,
  Pointer<_DataBlob> pDataOut,
);
typedef _CryptProtectDart = int Function(
  Pointer<_DataBlob> pDataIn,
  Pointer<Utf16> szDataDescr,
  Pointer<_DataBlob> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  int dwFlags,
  Pointer<_DataBlob> pDataOut,
);

typedef _CryptUnprotectNative = Int32 Function(
  Pointer<_DataBlob> pDataIn,
  Pointer<Pointer<Utf16>> ppszDataDescr,
  Pointer<_DataBlob> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  Uint32 dwFlags,
  Pointer<_DataBlob> pDataOut,
);
typedef _CryptUnprotectDart = int Function(
  Pointer<_DataBlob> pDataIn,
  Pointer<Pointer<Utf16>> ppszDataDescr,
  Pointer<_DataBlob> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  int dwFlags,
  Pointer<_DataBlob> pDataOut,
);

typedef _LocalAllocNative = Pointer<Void> Function(Uint32 uFlags, IntPtr uBytes);
typedef _LocalAllocDart = Pointer<Void> Function(int uFlags, int uBytes);
typedef _LocalFreeNative = Pointer<Void> Function(Pointer<Void> hMem);
typedef _LocalFreeDart = Pointer<Void> Function(Pointer<Void> hMem);

final class Utf16 extends Opaque {}

/// Windows DPAPI (CryptProtectData / CryptUnprotectData) wrapper using pure dart:ffi.
class WindowsDpapi {
  static const _cryptProtectUiForbidden = 0x1;
  static const _lmemZeroInit = 0x0040;

  static DynamicLibrary? _crypt32;
  static DynamicLibrary? _kernel32;

  static DynamicLibrary get _cryptLib =>
      _crypt32 ??= DynamicLibrary.open('crypt32.dll');
  static DynamicLibrary get _kernelLib =>
      _kernel32 ??= DynamicLibrary.open('kernel32.dll');

  static Uint8List? protect(Uint8List plaintext) {
    if (!Platform.isWindows) return null;
    final alloc = _kernelLib
        .lookupFunction<_LocalAllocNative, _LocalAllocDart>('LocalAlloc');
    final free = _kernelLib
        .lookupFunction<_LocalFreeNative, _LocalFreeDart>('LocalFree');
    final protectFn = _cryptLib
        .lookupFunction<_CryptProtectNative, _CryptProtectDart>(
            'CryptProtectData');

    final inBuf = alloc(_lmemZeroInit, plaintext.length).cast<Uint8>();
    final inBlob = alloc(_lmemZeroInit, sizeOf<_DataBlob>()).cast<_DataBlob>();
    final outBlob = alloc(_lmemZeroInit, sizeOf<_DataBlob>()).cast<_DataBlob>();

    if (inBuf == nullptr || inBlob == nullptr || outBlob == nullptr) {
      if (inBuf != nullptr) free(inBuf.cast());
      if (inBlob != nullptr) free(inBlob.cast());
      if (outBlob != nullptr) free(outBlob.cast());
      return null;
    }

    try {
      inBuf.asTypedList(plaintext.length).setAll(0, plaintext);
      inBlob.ref.cbData = plaintext.length;
      inBlob.ref.pbData = inBuf;

      final ok = protectFn(
        inBlob,
        nullptr,
        nullptr,
        nullptr,
        nullptr,
        _cryptProtectUiForbidden,
        outBlob,
      );
      if (ok == 0 || outBlob.ref.pbData == nullptr) return null;
      try {
        return Uint8List.fromList(
          outBlob.ref.pbData.asTypedList(outBlob.ref.cbData),
        );
      } finally {
        free(outBlob.ref.pbData.cast());
      }
    } finally {
      free(inBuf.cast());
      free(inBlob.cast());
      free(outBlob.cast());
    }
  }

  static Uint8List? unprotect(Uint8List ciphertext) {
    if (!Platform.isWindows) return null;
    final alloc = _kernelLib
        .lookupFunction<_LocalAllocNative, _LocalAllocDart>('LocalAlloc');
    final free = _kernelLib
        .lookupFunction<_LocalFreeNative, _LocalFreeDart>('LocalFree');
    final unprotectFn = _cryptLib
        .lookupFunction<_CryptUnprotectNative, _CryptUnprotectDart>(
            'CryptUnprotectData');

    final inBuf = alloc(_lmemZeroInit, ciphertext.length).cast<Uint8>();
    final inBlob = alloc(_lmemZeroInit, sizeOf<_DataBlob>()).cast<_DataBlob>();
    final outBlob = alloc(_lmemZeroInit, sizeOf<_DataBlob>()).cast<_DataBlob>();

    if (inBuf == nullptr || inBlob == nullptr || outBlob == nullptr) {
      if (inBuf != nullptr) free(inBuf.cast());
      if (inBlob != nullptr) free(inBlob.cast());
      if (outBlob != nullptr) free(outBlob.cast());
      return null;
    }

    try {
      inBuf.asTypedList(ciphertext.length).setAll(0, ciphertext);
      inBlob.ref.cbData = ciphertext.length;
      inBlob.ref.pbData = inBuf;

      final ok = unprotectFn(
        inBlob,
        nullptr,
        nullptr,
        nullptr,
        nullptr,
        _cryptProtectUiForbidden,
        outBlob,
      );
      if (ok == 0 || outBlob.ref.pbData == nullptr) return null;
      try {
        return Uint8List.fromList(
          outBlob.ref.pbData.asTypedList(outBlob.ref.cbData),
        );
      } finally {
        free(outBlob.ref.pbData.cast());
      }
    } finally {
      free(inBuf.cast());
      free(inBlob.cast());
      free(outBlob.cast());
    }
  }
}
