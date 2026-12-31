#include "licensing_channel.h"

#include <flutter/standard_method_codec.h>

#include <variant>

#include "licensing_crypto.h"

std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
RegisterLicensingChannel(flutter::BinaryMessenger* messenger) {
  using flutter::EncodableMap;
  using flutter::EncodableValue;
  auto channel = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "com.rk.inventrix/licensing",
      &flutter::StandardMethodCodec::GetInstance());

  channel->SetMethodCallHandler([](const auto& call, auto result) {
    const std::string& method = call.method_name();
    if (method == "identity") {
      licensing::DeviceIdentity identity;
      if (!licensing::GetIdentity(&identity)) {
        result->Error("licensing", "identity");
        return;
      }
      result->Success(EncodableValue(EncodableMap{
          {EncodableValue("publicKey"), EncodableValue(identity.public_key)},
          {EncodableValue("hardwareBacked"),
           EncodableValue(identity.hardware_backed)},
          {EncodableValue("hardwareHint"),
           EncodableValue(identity.hardware_hint)},
      }));
      return;
    }
    const auto* input = call.arguments()
                            ? std::get_if<licensing::Bytes>(call.arguments())
                            : nullptr;
    if (method != "sign" && method != "protect" && method != "unprotect") {
      result->NotImplemented();
      return;
    }
    licensing::Bytes out;
    const bool ok =
        input != nullptr &&
        (method == "sign"      ? licensing::Sign(*input, &out)
         : method == "protect" ? licensing::Protect(*input, &out)
                               : licensing::Unprotect(*input, &out));
    if (ok) {
      result->Success(EncodableValue(out));
    } else {
      result->Error("licensing", method);
    }
  });
  return channel;
}
