#ifndef RUNNER_LICENSING_CRYPTO_H_
#define RUNNER_LICENSING_CRYPTO_H_

#include <cstdint>
#include <string>
#include <vector>

namespace licensing {

using Bytes = std::vector<uint8_t>;

struct DeviceIdentity {
  Bytes public_key;  // X.509 SubjectPublicKeyInfo, DER.
  bool hardware_backed = false;
  std::string hardware_hint;
};

// Each returns false on failure and never replaces an existing key.
bool GetIdentity(DeviceIdentity* identity);
bool Sign(const Bytes& data, Bytes* signature);  // Raw r||s, 64 bytes.
bool Protect(const Bytes& data, Bytes* out);
bool Unprotect(const Bytes& data, Bytes* out);

}  // namespace licensing

#endif  // RUNNER_LICENSING_CRYPTO_H_
