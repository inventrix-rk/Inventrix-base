#ifndef RUNNER_LICENSING_CHANNEL_H_
#define RUNNER_LICENSING_CHANNEL_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>

// Device identity (CNG, TPM when available) and DPAPI protection of the local
// licence state. The returned channel must stay alive with the engine.
std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
RegisterLicensingChannel(flutter::BinaryMessenger* messenger);

#endif  // RUNNER_LICENSING_CHANNEL_H_
