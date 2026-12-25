#if !__has_feature(objc_arc)
#error should be compiled with -fobjc-arc
#endif

#include <Security/Security.h>

#include <readpassphrase.h>

#include <cstdlib>
#include <array>
#include <iostream>
#include <memory>
#include <type_traits>

int main(int argc, char* argv[]) {
  if (argc < 3) {
    std::cerr << "usage: " << argv[0] << " account service\n";
    return EXIT_FAILURE;
  }

  std::shared_ptr<std::remove_pointer_t<CFStringRef>> account(
      CFStringCreateWithCString(nullptr, argv[1], kCFStringEncodingUTF8),
      &CFRelease);
  std::shared_ptr<std::remove_pointer_t<CFStringRef>> service(
      CFStringCreateWithCString(nullptr, argv[2], kCFStringEncodingUTF8),
      &CFRelease);

  std::array<char, 256> buffer;
  if (!readpassphrase("password: ", buffer.data(), buffer.size(), RPP_ECHO_OFF)) {
    std::cerr << "failed to readpassphrase\n";
    return EXIT_FAILURE;
  }

  std::shared_ptr<std::remove_pointer_t<CFDataRef>> password(
      CFDataCreate(nullptr, reinterpret_cast<const UInt8*>(buffer.data()), std::strlen(buffer.data())),
      &CFRelease);

  CFErrorRef error = nullptr;
  SecAccessControlRef access_control = SecAccessControlCreateWithFlags(
      nullptr,
      kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
      kSecAccessControlBiometryCurrentSet,
      &error);
  if (!access_control) {
    std::cerr << "failed to SecAccessControlCreateWithFlags: " << CFErrorGetCode(error) << "\n";
    return EXIT_FAILURE;
  }

  std::shared_ptr<std::remove_pointer_t<CFMutableDictionaryRef>> query(
      CFDictionaryCreateMutable(
          nullptr,
          0,
          &kCFTypeDictionaryKeyCallBacks,
          &kCFTypeDictionaryValueCallBacks),
      &CFRelease);

  CFDictionarySetValue(query.get(), kSecClass, kSecClassGenericPassword);
  CFDictionarySetValue(query.get(), kSecAttrAccessControl, access_control);
  CFDictionarySetValue(query.get(), kSecAttrAccount, account.get());
  CFDictionarySetValue(query.get(), kSecAttrService, service.get());
  CFDictionarySetValue(query.get(), kSecValueData, password.get());

  OSStatus status = SecItemAdd(query.get(), nullptr);
  if (status != errSecSuccess) {
    std::cerr << "failed to SecItemAdd: " << status << "\n";
    return EXIT_FAILURE;
  }

  return EXIT_SUCCESS;
}
