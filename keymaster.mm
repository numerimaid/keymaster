#if !__has_feature(objc_arc)
#error should be compiled with -fobjc-arc
#endif

#include <Security/Security.h>

#include <fcntl.h>
#include <termios.h>
#include <unistd.h>

#include <cerrno>
#include <cstdlib>

#include <exception>
#include <iostream>
#include <memory>
#include <optional>
#include <sstream>
#include <stdexcept>
#include <string_view>
#include <string>
#include <system_error>
#include <type_traits>
#include <utility>
#include <vector>

struct cf_deleter {
  void operator()(CFTypeRef ref) {
    CFRelease(ref);
  }
};

using cf_string_t = std::unique_ptr<std::remove_pointer_t<CFStringRef>, cf_deleter>;
using cf_dictionary_t = std::unique_ptr<std::remove_pointer_t<CFMutableDictionaryRef>, cf_deleter>;

cf_dictionary_t make_cf_dictionary() {
  return cf_dictionary_t(
      CFDictionaryCreateMutable(
          nullptr,
          0,
          &kCFTypeDictionaryKeyCallBacks,
          &kCFTypeDictionaryValueCallBacks));
}

std::optional<std::string> get_utf8_string(CFStringRef str) {
  if (const char* ptr = CFStringGetCStringPtr(str, kCFStringEncodingUTF8)) {
    return ptr;
  }
  CFIndex utf16_length = CFStringGetLength(str);
  CFIndex max_size = CFStringGetMaximumSizeForEncoding(utf16_length, kCFStringEncodingUTF8);
  if (max_size != kCFNotFound) {
    std::vector<char> buffer(max_size + 1);
    if (CFStringGetCString(str, buffer.data(), buffer.size(), kCFStringEncodingUTF8)) {
      return buffer.data();
    }
  }
  return std::nullopt;
}

class sec_error_category : public std::error_category {
  const char* name() const noexcept override {
    return "sec";
  }

  std::string message(int code) const override {
    if (cf_string_t str = cf_string_t(SecCopyErrorMessageString(code, nullptr))) {
      if (const std::optional<std::string> message = get_utf8_string(str.get())) {
        return *message;
      }
    }
    std::ostringstream out;
    out << "sec error " << code;
    return out.str();
  }
};

template <class T>
class scope_exit {
public:
  explicit scope_exit(T&& function)
    : function_(std::forward<T>(function)) {}

  ~scope_exit() noexcept {
    try {
      function_();
    } catch (...) {}
  }

private:
  T function_;

  scope_exit(const scope_exit&) = delete;
  scope_exit& operator=(const scope_exit&) = delete;
};

template <class T>
std::vector<T> read_secret(std::string_view prompt) {
  if (!isatty(STDIN_FILENO)) {
    throw std::runtime_error("standard input is not a tty");
  }

  int fd = open("/dev/tty", O_RDWR | O_CLOEXEC);
  if (fd == -1) {
    throw std::system_error(errno, std::system_category(), "failed to open");
  }
  scope_exit close_fd([&]{ close(fd); });

  std::vector<T> secret;

  {
    struct termios save = {};
    if (tcgetattr(fd, &save) == -1) {
      throw std::system_error(errno, std::system_category(), "failed to tcgetattr");
    }

    struct termios term = save;
    term.c_lflag &= ~ECHO;
    if (tcsetattr(fd, TCSAFLUSH, &term) == -1) {
      throw std::system_error(errno, std::system_category(), "failed to tcsetattr");
    }
    scope_exit restore_terminal([&]{ tcsetattr(fd, TCSAFLUSH, &save); });

    while (true) {
      if (write(fd, prompt.data(), prompt.size()) == -1) {
        if (errno == EINTR) {
          continue;
        }
        throw std::system_error(errno, std::system_category(), "failed to write");
      }
      break;
    }

    char c = 0;
    while (true) {
      const ssize_t result = read(fd, &c, 1);
      if (result == -1) {
        if (errno == EINTR) {
          continue;
        }
        throw std::system_error(errno, std::system_category(), "failed to read");
      } else if (result == 0) {
        break;
      }

      if (c == '\n' || c == '\r') {
        break;
      } else if (c == '\b' || c == 127) {
        if (!secret.empty()) {
          secret.pop_back();
        }
      } else {
        secret.push_back(c);
      }
    }
  }

  while (true) {
    if (write(fd, "\n", 1) == -1) {
      if (errno == EINTR) {
        continue;
      }
      throw std::system_error(errno, std::system_category(), "failed to write");
    }
    break;
  }

  return secret;
}

void add(const cf_string_t& account, const cf_string_t& service) {
  std::vector<UInt8> buffer = read_secret<UInt8>("Secret: ");

  std::unique_ptr<std::remove_pointer_t<CFDataRef>, cf_deleter> secret(
      CFDataCreate(nullptr, buffer.data(), buffer.size()));

  CFErrorRef error = nullptr;
  std::unique_ptr<std::remove_pointer_t<SecAccessControlRef>, cf_deleter> access_control(
      SecAccessControlCreateWithFlags(
            nullptr,
            kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
            kSecAccessControlBiometryCurrentSet,
            &error));
  scope_exit release_error([&]{ if (error) CFRelease(error); });
  if (!access_control) {
    std::optional<std::string> message;
    if (cf_string_t str = cf_string_t(CFErrorCopyDescription(error))) {
      message = get_utf8_string(str.get());
    }
    std::ostringstream out;
    out << "failed to SecAccessControlCreateWithFlags: ";
    if (message) {
      out << *message;
    } else {
      out << "cf error " << CFErrorGetCode(error);
    }
    throw std::runtime_error(out.str());
  }

  cf_dictionary_t query = make_cf_dictionary();
  CFDictionarySetValue(query.get(), kSecClass, kSecClassGenericPassword);
  CFDictionarySetValue(query.get(), kSecUseDataProtectionKeychain, kCFBooleanTrue);
  CFDictionarySetValue(query.get(), kSecAttrAccount, account.get());
  CFDictionarySetValue(query.get(), kSecAttrService, service.get());
  CFDictionarySetValue(query.get(), kSecAttrAccessControl, access_control.get());
  CFDictionarySetValue(query.get(), kSecValueData, secret.get());

  OSStatus status = SecItemAdd(query.get(), nullptr);
  if (status != errSecSuccess) {
    throw std::system_error(status, sec_error_category(), "failed to SecItemAdd");
  }
}

void del(const cf_string_t& account, const cf_string_t& service) {
  cf_dictionary_t query = make_cf_dictionary();
  CFDictionarySetValue(query.get(), kSecClass, kSecClassGenericPassword);
  CFDictionarySetValue(query.get(), kSecUseDataProtectionKeychain, kCFBooleanTrue);
  CFDictionarySetValue(query.get(), kSecAttrAccount, account.get());
  CFDictionarySetValue(query.get(), kSecAttrService, service.get());

  OSStatus status = SecItemDelete(query.get());
  if (status != errSecSuccess) {
    throw std::system_error(status, sec_error_category(), "failed to SecItemDelete");
  }
}

void get(const cf_string_t& account, const cf_string_t& service) {
  cf_dictionary_t query = make_cf_dictionary();
  CFDictionarySetValue(query.get(), kSecClass, kSecClassGenericPassword);
  CFDictionarySetValue(query.get(), kSecUseDataProtectionKeychain, kCFBooleanTrue);
  CFDictionarySetValue(query.get(), kSecAttrAccount, account.get());
  CFDictionarySetValue(query.get(), kSecAttrService, service.get());
  CFDictionarySetValue(query.get(), kSecReturnData, kCFBooleanTrue);
  CFDictionarySetValue(query.get(), kSecMatchLimit, kSecMatchLimitOne);

  CFTypeRef result = nullptr;
  OSStatus status = SecItemCopyMatching(query.get(), &result);
  scope_exit release_result([&]{ if (result) CFRelease(result); });
  if (status != errSecSuccess || !result || CFGetTypeID(result) != CFDataGetTypeID()) {
    throw std::system_error(status, sec_error_category(), "failed to SecItemCopyMatching");
  }

  CFDataRef data = static_cast<CFDataRef>(result);
  const std::string_view secret(reinterpret_cast<const char*>(CFDataGetBytePtr(data)), CFDataGetLength(data));
  std::cout << secret << std::flush;
}

void usage(std::string_view program) {
  std::cerr << "usage: " << program << " add|del|get account service\n";
}

int main(int argc, char* argv[]) {
  try {
    if (argc < 2) {
      usage(argv[0]);
      return EXIT_FAILURE;
    }

    const std::string_view command(argv[1]);
    if (command == "help" || command == "-h" || command == "--help") {
      usage(argv[0]);
      return EXIT_SUCCESS;
    }
    if (argc < 4 || (command != "add" && command != "del" && command != "get")) {
      usage(argv[0]);
      return EXIT_FAILURE;
    }

    cf_string_t account(CFStringCreateWithCString(nullptr, argv[2], kCFStringEncodingUTF8));
    cf_string_t service(CFStringCreateWithCString(nullptr, argv[3], kCFStringEncodingUTF8));
    if (!account || !service) {
      throw std::runtime_error("failed to CFStringCreateWithCString");
    }

    if (command == "add") {
      add(account, service);
    } else if (command == "del") {
      del(account, service);
    } else if (command == "get") {
      get(account, service);
    }
    return EXIT_SUCCESS;
  } catch (const std::exception& e) {
    std::cerr << e.what() << "\n";
  } catch (...) {
    std::cerr << "caught unknown exception\n";
  }
  return EXIT_FAILURE;
}
