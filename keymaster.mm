#if !__has_feature(objc_arc)
#error should be compiled with -fobjc-arc
#endif

#include <Security/Security.h>

#include <readpassphrase.h>

#include <fcntl.h>
#include <termios.h>
#include <unistd.h>

#include <cerrno>
#include <cstdlib>

#include <array>
#include <iostream>
#include <memory>
#include <stdexcept>
#include <string>
#include <system_error>
#include <type_traits>
#include <utility>
#include <vector>

template <class T>
class scope_exit {
public:
  explicit scope_exit(T&& function)
    : execute_(true), function_(std::forward<T>(function)) {}

  scope_exit(scope_exit&& that)
    : execute_(that.execute_), function_(std::move(that.function_)) {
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

class file_descriptor {
public:
  explicit file_descriptor(int fd = -1) : fd_(fd) {}
  file_descriptor(const file_descriptor&) = delete;
  file_descriptor& operator=(const file_descriptor&) = delete;

  ~file_descriptor() {
    if (fd_ != -1) {
      close(fd_);
    }
  }

  int get() const {
    return fd_;
  }

private:
  int fd_;
};

template <class T>
void read_secret(const std::string_view& prompt, std::vector<T>& secret) {
  if (!isatty(STDIN_FILENO)) {
    throw std::runtime_error("standard input is not a tty");
  }

  int fd = open("/dev/tty", O_RDWR | O_CLOEXEC);
  if (fd == -1) {
    throw std::system_error(errno, std::system_category(), "failed to open");
  }
  AUTO_SCOPE_EXIT([&]{ close(fd); });

  struct termios save = {};
  if (tcgetattr(fd, &save) == -1) {
    throw std::system_error(errno, std::system_category(), "failed to tcgetattr");
  }

  struct termios term = save;
  term.c_lflag &= ~ECHO;
  if (tcsetattr(fd, TCSAFLUSH, &term) == -1) {
    throw std::system_error(errno, std::system_category(), "failed to tcsetattr");
  }

  {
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
}

int add(const std::vector<const char*> args) {
  std::shared_ptr<std::remove_pointer_t<CFStringRef>> account(
      CFStringCreateWithCString(nullptr, args.at(0), kCFStringEncodingUTF8),
      &CFRelease);
  std::shared_ptr<std::remove_pointer_t<CFStringRef>> service(
      CFStringCreateWithCString(nullptr, args.at(1), kCFStringEncodingUTF8),
      &CFRelease);

  // std::vector<UInt8> buffer;
  // try {
  //   read_secret("Secret: ", buffer);
  // } catch (const std::exception& e) {
  //   std::cerr << e.what() << "\n";
  //   return EXIT_FAILURE;
  // }
  std::vector<UInt8> buffer(16);
  if (!readpassphrase("Secret: ", reinterpret_cast<char*>(buffer.data()), buffer.size(), RPP_ECHO_OFF)) {
    std::cerr << "failed to readpassphrase: " << errno << "\n";
    return EXIT_FAILURE;
  }

  std::shared_ptr<std::remove_pointer_t<CFDataRef>> password(
      CFDataCreate(nullptr, buffer.data(), buffer.size()),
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

int get(const std::vector<const char*>& args) {
  std::shared_ptr<std::remove_pointer_t<CFStringRef>> account(
      CFStringCreateWithCString(nullptr, args.at(0), kCFStringEncodingUTF8),
      &CFRelease);
  std::shared_ptr<std::remove_pointer_t<CFStringRef>> service(
      CFStringCreateWithCString(nullptr, args.at(1), kCFStringEncodingUTF8),
      &CFRelease);

  std::shared_ptr<std::remove_pointer_t<CFMutableDictionaryRef>> query(
      CFDictionaryCreateMutable(
          nullptr,
          0,
          &kCFTypeDictionaryKeyCallBacks,
          &kCFTypeDictionaryValueCallBacks),
      &CFRelease);

  CFDictionarySetValue(query.get(), kSecClass, kSecClassGenericPassword);
  CFDictionarySetValue(query.get(), kSecAttrService, service.get());
  CFDictionarySetValue(query.get(), kSecReturnData, kCFBooleanTrue);
  CFDictionarySetValue(query.get(), kSecMatchLimit, kSecMatchLimitOne);

  CFTypeRef result = nullptr;
  OSStatus status = SecItemCopyMatching(query.get(), &result);
  if (status != errSecSuccess || !result || CFGetTypeID(result) != CFDataGetTypeID()) {
    std::cerr << "failed to SecItemCopyMatching: " << status << "\n";
    return EXIT_FAILURE;
  }

  CFDataRef data = static_cast<CFDataRef>(result);
  std::string_view password(reinterpret_cast<const char*>(CFDataGetBytePtr(data)), CFDataGetLength(data));
  std::cout << password << std::flush;
  return EXIT_SUCCESS;
}

int del(const std::vector<const char*>& args) {
  std::shared_ptr<std::remove_pointer_t<CFStringRef>> account(
      CFStringCreateWithCString(nullptr, args.at(0), kCFStringEncodingUTF8),
      &CFRelease);
  std::shared_ptr<std::remove_pointer_t<CFStringRef>> service(
      CFStringCreateWithCString(nullptr, args.at(1), kCFStringEncodingUTF8),
      &CFRelease);

  std::shared_ptr<std::remove_pointer_t<CFMutableDictionaryRef>> query(
      CFDictionaryCreateMutable(
          nullptr,
          0,
          &kCFTypeDictionaryKeyCallBacks,
          &kCFTypeDictionaryValueCallBacks),
      &CFRelease);

  CFDictionarySetValue(query.get(), kSecClass, kSecClassGenericPassword);
  CFDictionarySetValue(query.get(), kSecAttrService, service.get());
  CFDictionarySetValue(query.get(), kSecReturnData, kCFBooleanTrue);

  OSStatus status = SecItemDelete(query.get());
  if (status != errSecSuccess) {
    std::cerr << "failed to SecItemDelete: " << status << "\n";
    return EXIT_FAILURE;
  }

  return EXIT_SUCCESS;
}

int main(int argc, char* argv[]) {
  if (argc < 2) {
    std::cerr << "usage: " << argv[0] << " command args...\n";
    return EXIT_FAILURE;
  }
  const std::string_view command(argv[1]);
  std::vector<const char*> args(argv + 2, argv + argc);
  if (command == "add") {
    add(args);
  } else if (command == "del") {
    del(args);
  } else if (command == "get") {
    get(args);
  }

  return EXIT_FAILURE;
}
