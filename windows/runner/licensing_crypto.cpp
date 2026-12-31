#include "licensing_crypto.h"

#include <windows.h>

#include <bcrypt.h>
#include <dpapi.h>
#include <ncrypt.h>

#include <utility>

namespace licensing {
namespace {

constexpr wchar_t kKeyName[] = L"com.rk.inventrix.licensing.device.v1";
constexpr wchar_t kTpmProvider[] = L"Microsoft Platform Crypto Provider";
constexpr wchar_t kSoftwareProvider[] =
    L"Microsoft Software Key Storage Provider";

class Handle {
 public:
  Handle() = default;
  ~Handle() {
    if (value) NCryptFreeObject(value);
  }
  Handle(const Handle&) = delete;
  Handle& operator=(const Handle&) = delete;
  ULONG_PTR value = 0;
};

// Opens the existing key in |provider_name|. |missing| is true only when the
// provider works and definitely has no such key.
bool OpenKey(const wchar_t* provider_name, Handle* provider, Handle* key,
             bool* missing) {
  *missing = false;
  if (NCryptOpenStorageProvider(&provider->value, provider_name, 0) !=
      ERROR_SUCCESS) {
    return false;
  }
  const SECURITY_STATUS status =
      NCryptOpenKey(provider->value, &key->value, kKeyName, 0, 0);
  *missing = status == NTE_BAD_KEYSET || status == NTE_NO_KEY;
  return status == ERROR_SUCCESS;
}

bool CreateKey(NCRYPT_PROV_HANDLE provider, Handle* key) {
  if (NCryptCreatePersistedKey(provider, &key->value,
                               NCRYPT_ECDSA_P256_ALGORITHM, kKeyName, 0,
                               0) != ERROR_SUCCESS) {
    return false;
  }
  // No export policy is set: CNG private keys are then not exportable.
  if (NCryptFinalizeKey(key->value, 0) != ERROR_SUCCESS) {
    NCryptDeleteKey(key->value, 0);
    key->value = 0;
    return false;
  }
  return true;
}

// TPM first, then software. A key that already exists is always preferred, so
// a temporarily unavailable TPM does not silently create a second identity.
bool DeviceKey(Handle* provider, Handle* key, bool* hardware) {
  bool missing = false;
  if (OpenKey(kTpmProvider, provider, key, &missing)) {
    *hardware = true;
    return true;
  }
  Handle software_provider;
  Handle software_key;
  bool software_missing = false;
  if (OpenKey(kSoftwareProvider, &software_provider, &software_key,
              &software_missing)) {
    *hardware = false;
    std::swap(provider->value, software_provider.value);
    std::swap(key->value, software_key.value);
    return true;
  }
  if (!software_missing) return false;
  if (provider->value && missing && CreateKey(provider->value, key)) {
    *hardware = true;
    return true;
  }
  *hardware = false;
  std::swap(provider->value, software_provider.value);
  return CreateKey(provider->value, key);
}

bool Sha256(const Bytes& data, Bytes* digest) {
  digest->assign(32, 0);
  return BCryptHash(BCRYPT_SHA256_ALG_HANDLE, nullptr, 0,
                    const_cast<PUCHAR>(data.data()),
                    static_cast<ULONG>(data.size()), digest->data(),
                    32) == 0;
}

// Hash of the Windows installation ID. A hint for the administrator only.
std::string HardwareHint() {
  wchar_t guid[64] = {};
  DWORD size = sizeof(guid);
  if (RegGetValueW(HKEY_LOCAL_MACHINE, L"SOFTWARE\\Microsoft\\Cryptography",
                   L"MachineGuid", RRF_RT_REG_SZ | RRF_SUBKEY_WOW6464KEY,
                   nullptr, guid, &size) != ERROR_SUCCESS) {
    return "";
  }
  const std::string prefix = "inventrix-hint:";
  Bytes input(prefix.begin(), prefix.end());
  for (const wchar_t* c = guid; *c; ++c) {
    input.push_back(static_cast<uint8_t>(*c));
  }
  Bytes digest;
  if (!Sha256(input, &digest)) return "";
  static const char* kHex = "0123456789abcdef";
  std::string hex;
  for (uint8_t b : digest) {
    hex += kHex[b >> 4];
    hex += kHex[b & 15];
  }
  return hex;
}

bool Dpapi(bool protect, const Bytes& data, Bytes* out) {
  DATA_BLOB in = {static_cast<DWORD>(data.size()),
                  const_cast<BYTE*>(data.data())};
  DATA_BLOB result = {0, nullptr};
  const BOOL ok =
      protect ? CryptProtectData(&in, L"Inventrix licence", nullptr, nullptr,
                                 nullptr, CRYPTPROTECT_UI_FORBIDDEN, &result)
              : CryptUnprotectData(&in, nullptr, nullptr, nullptr, nullptr,
                                   CRYPTPROTECT_UI_FORBIDDEN, &result);
  if (!ok) return false;
  out->assign(result.pbData, result.pbData + result.cbData);
  LocalFree(result.pbData);
  return true;
}

}  // namespace

bool GetIdentity(DeviceIdentity* identity) {
  Handle provider;
  Handle key;
  if (!DeviceKey(&provider, &key, &identity->hardware_backed)) return false;
  // BCRYPT_ECCKEY_BLOB header followed by X and Y (32 bytes each).
  uint8_t blob[sizeof(BCRYPT_ECCKEY_BLOB) + 64] = {};
  DWORD size = 0;
  if (NCryptExportKey(key.value, 0, BCRYPT_ECCPUBLIC_BLOB, nullptr, blob,
                      sizeof(blob), &size, 0) != ERROR_SUCCESS ||
      size != sizeof(blob)) {
    return false;
  }
  identity->public_key = {0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48,
                          0xce, 0x3d, 0x02, 0x01, 0x06, 0x08, 0x2a, 0x86, 0x48,
                          0xce, 0x3d, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00, 0x04};
  identity->public_key.insert(identity->public_key.end(),
                              blob + sizeof(BCRYPT_ECCKEY_BLOB), blob + size);
  identity->hardware_hint = HardwareHint();
  return true;
}

bool Sign(const Bytes& data, Bytes* signature) {
  Handle provider;
  Handle key;
  bool hardware = false;
  Bytes digest;
  if (!DeviceKey(&provider, &key, &hardware) || !Sha256(data, &digest)) {
    return false;
  }
  signature->assign(64, 0);
  DWORD size = 0;
  return NCryptSignHash(key.value, nullptr, digest.data(), 32,
                        signature->data(), 64, &size, 0) == ERROR_SUCCESS &&
         size == 64;
}

bool Protect(const Bytes& data, Bytes* out) { return Dpapi(true, data, out); }

bool Unprotect(const Bytes& data, Bytes* out) {
  return Dpapi(false, data, out);
}

}  // namespace licensing
