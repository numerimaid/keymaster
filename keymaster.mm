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
#include <stdexcept>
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

template <class T>
class scope_exit {
public:
  explicit scope_exit(T&& function)
    : execute_(true),
      function_(std::forward<T>(function)) {}

  scope_exit(scope_exit&& that)
    : execute_(that.execute_),
    function_(std::move(that.function_)) {
    that.release();
  }

  ~scope_exit() {
    try {
      if (execute_) {
        function_();
      }
    } catch (...) {}
  }

  void release() {
    execute_ = false;
  }

private:
  bool execute_;
  T function_;

  scope_exit(const scope_exit&) = delete;
  scope_exit& operator=(const scope_exit&) = delete;
};

template <class T>
scope_exit<std::decay_t<T>> make_scope_exit(T&& function) {
  return scope_exit<std::decay_t<T>>(std::forward<T>(function));
}

#define PP_CAT_IMPL(x, y) x ## y
#define PP_CAT(x, y) PP_CAT_IMPL(x, y)

#define AUTO_SCOPE_EXIT(function) \
  const auto PP_CAT(auto_acope_exit_, __LINE__) = make_scope_exit(function) \
/**/

template <class T>
std::vector<T> read_secret(const std::string_view& prompt) {
  if (!isatty(STDIN_FILENO)) {
    throw std::runtime_error("standard input is not a tty");
  }

  int fd = open("/dev/tty", O_RDWR | O_CLOEXEC);
  if (fd == -1) {
    throw std::system_error(errno, std::system_category(), "failed to open");
  }
  AUTO_SCOPE_EXIT([&]{ close(fd); });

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

    AUTO_SCOPE_EXIT([&]{ tcsetattr(fd, TCSAFLUSH, &save); });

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

int add(const cf_string_t& account, const cf_string_t& service) {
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
  AUTO_SCOPE_EXIT([&]{ if (error) { CFRelease(error); } });
  if (!access_control) {
    std::cerr << "failed to SecAccessControlCreateWithFlags: " << CFErrorGetCode(error) << "\n";
    return EXIT_FAILURE;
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
    std::cerr << "failed to SecItemAdd: " << status << "\n";
    return EXIT_FAILURE;
  }

  return EXIT_SUCCESS;
}

int del(const cf_string_t& account, const cf_string_t& service) {
  cf_dictionary_t query = make_cf_dictionary();
  CFDictionarySetValue(query.get(), kSecClass, kSecClassGenericPassword);
  CFDictionarySetValue(query.get(), kSecUseDataProtectionKeychain, kCFBooleanTrue);
  CFDictionarySetValue(query.get(), kSecAttrAccount, account.get());
  CFDictionarySetValue(query.get(), kSecAttrService, service.get());

  OSStatus status = SecItemDelete(query.get());
  if (status != errSecSuccess) {
    std::cerr << "failed to SecItemDelete: " << status << "\n";
    return EXIT_FAILURE;
  }

  return EXIT_SUCCESS;
}

int get(const cf_string_t& account, const cf_string_t& service) {
  cf_dictionary_t query = make_cf_dictionary();
  CFDictionarySetValue(query.get(), kSecClass, kSecClassGenericPassword);
  CFDictionarySetValue(query.get(), kSecUseDataProtectionKeychain, kCFBooleanTrue);
  CFDictionarySetValue(query.get(), kSecAttrAccount, account.get());
  CFDictionarySetValue(query.get(), kSecAttrService, service.get());
  CFDictionarySetValue(query.get(), kSecReturnData, kCFBooleanTrue);
  CFDictionarySetValue(query.get(), kSecMatchLimit, kSecMatchLimitOne);

  CFTypeRef result = nullptr;
  OSStatus status = SecItemCopyMatching(query.get(), &result);
  AUTO_SCOPE_EXIT([&]{ if (result) { CFRelease(result); } });
  if (status != errSecSuccess || !result || CFGetTypeID(result) != CFDataGetTypeID()) {
    std::cerr << "failed to SecItemCopyMatching: " << status << "\n";
    return EXIT_FAILURE;
  }

  CFDataRef data = static_cast<CFDataRef>(result);
  std::string_view secret(reinterpret_cast<const char*>(CFDataGetBytePtr(data)), CFDataGetLength(data));
  std::cout << secret << std::flush;
  return EXIT_SUCCESS;
}

void usage(const std::string_view& program) {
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
      std::cerr << "failed to CFStringCreateWithCString\n";
      return EXIT_FAILURE;
    }

    if (command == "add") {
      return add(account, service);
    } else if (command == "del") {
      return del(account, service);
    } else {
      return get(account, service);
    }
  } catch (const std::exception& e) {
    std::cerr << e.what() << "\n";
    return EXIT_FAILURE;
  }
}
