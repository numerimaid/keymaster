// SPDX-FileCopyrightText: 2026 numerimaid.com
// SPDX-License-Identifier: GPL-3.0-or-later

#define __STDC_WANT_LIB_EXT1__ 1

#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>

#include <fcntl.h>
#include <signal.h>
#include <string.h>
#include <termios.h>
#include <unistd.h>

#include <cstddef>
#include <cstdlib>

#include <array>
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

template <class T>
using cf_pointer = std::unique_ptr<std::remove_pointer_t<T>, cf_deleter>;

cf_pointer<CFMutableDictionaryRef> make_cf_dictionary() {
  return cf_pointer<CFMutableDictionaryRef>(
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
  const CFIndex max_size = CFStringGetMaximumSizeForEncoding(CFStringGetLength(str), kCFStringEncodingUTF8);
  if (max_size != kCFNotFound && max_size >= 0) {
    const CFIndex size = max_size + 1;
    std::vector<char> buffer(static_cast<std::size_t>(size));
    if (CFStringGetCString(str, buffer.data(), size, kCFStringEncodingUTF8)) {
      return buffer.data();
    }
  }
  return std::nullopt;
}

std::string get_bundle_string(CFStringRef key) {
  if (const CFBundleRef bundle = CFBundleGetMainBundle()) {
    if (const CFTypeRef value = CFBundleGetValueForInfoDictionaryKey(bundle, key)) {
      if (CFGetTypeID(value) == CFStringGetTypeID()) {
        if (const auto result = get_utf8_string(static_cast<CFStringRef>(value))) {
          return *result;
        }
      }
    }
  }
  throw std::runtime_error("failed to get bundle string");
}

class sec_error_category final : public std::error_category {
  const char* name() const noexcept override {
    return "sec";
  }

  std::string message(int code) const override {
    if (const auto str = cf_pointer<CFStringRef>(SecCopyErrorMessageString(code, nullptr))) {
      if (const auto message = get_utf8_string(str.get())) {
        return *message;
      }
    }
    std::ostringstream out;
    out << "sec error " << code;
    return out.str();
  }
};

const sec_error_category& sec_category() noexcept {
  static const sec_error_category category;
  return category;
}

template <class T>
class scope_exit {
public:
  explicit scope_exit(T function)
    : function_(std::move(function)) {}

  ~scope_exit() noexcept {
    function_();
  }

private:
  T function_;

  scope_exit(const scope_exit&) = delete;
  scope_exit& operator=(const scope_exit&) = delete;
};

std::array<UInt8, 1024> secret_buffer;
int tty_fd = -1;
struct termios term_saver = {};

extern "C" void die_handler(int) {
  // memset_sは非同期シグナル安全ではないので自前で消去する。
  volatile UInt8* p = secret_buffer.data();
  for (std::size_t i = 0; i < secret_buffer.size(); ++i) {
    p[i] = 0;
  }
  tcflush(tty_fd, TCIFLUSH);
  while (tcsetattr(tty_fd, TCSANOW, &term_saver) == -1 && errno == EINTR) {}
  _exit(EXIT_FAILURE);
}

void write_all(int fd, const char* data, std::size_t size) {
  while (size > 0) {
    const ssize_t result = write(fd, data, size);
    if (result == -1) {
      if (errno == EINTR) {
        continue;
      }
      throw std::system_error(errno, std::system_category(), "failed to write");
    }
    if (result <= 0 || static_cast<std::size_t>(result) > size) {
      throw std::runtime_error("unexpected result from write");
    }
    size -= static_cast<std::size_t>(result);
    data += result;
  }
}

std::ptrdiff_t read_secret(std::string_view prompt) {
  tty_fd = open("/dev/tty", O_RDWR | O_CLOEXEC);
  if (tty_fd == -1) {
    throw std::system_error(errno, std::system_category(), "failed to open");
  }

  const scope_exit close_tty([]{
    close(tty_fd);
    tty_fd = -1;
  });

  if (tcgetattr(tty_fd, &term_saver) == -1) {
    throw std::system_error(errno, std::system_category(), "failed to tcgetattr");
  }

  auto p = secret_buffer.begin();

  {
    static constexpr int signals_to_handle[] = {
      SIGHUP, SIGINT, SIGQUIT, SIGPIPE, SIGALRM, SIGTERM,
      SIGTSTP, SIGTTIN, SIGTTOU, SIGUSR1, SIGUSR2,
    };

    std::vector<struct sigaction> sigaction_savers;
    const scope_exit restore_signal_handlers([&]{
      for (std::size_t i = 0; i < sigaction_savers.size(); ++i) {
        sigaction(signals_to_handle[i], &sigaction_savers[i], nullptr);
      }
    });

    for (const int sig : signals_to_handle) {
      struct sigaction sa = {};
      sigfillset(&sa.sa_mask);
      sa.sa_handler = die_handler;
      struct sigaction saver = {};
      if (sigaction(sig, &sa, &saver) == -1) {
        throw std::system_error(errno, std::system_category(), "failed to sigaction");
      }
      sigaction_savers.push_back(saver);
    }

    struct termios term = term_saver;
    term.c_lflag &= ~static_cast<tcflag_t>(ECHO | ECHONL | ICANON);
    term.c_cc[VMIN] = 1;
    term.c_cc[VTIME] = 0;
    if (tcsetattr(tty_fd, TCSAFLUSH, &term) == -1) {
      throw std::system_error(errno, std::system_category(), "failed to tcsetattr");
    }
    const scope_exit restore_terminal([]{
      tcsetattr(tty_fd, TCSAFLUSH, &term_saver);
    });

    write_all(tty_fd, prompt.data(), prompt.size());

    while (true) {
      char c = 0;
      const ssize_t result = read(tty_fd, &c, 1);
      if (result == -1) {
        if (errno == EINTR) {
          continue;
        }
        throw std::system_error(errno, std::system_category(), "failed to read");
      } else if (result == 0) {
        throw std::runtime_error("unexpected eof");
      }

      if (c == '\n' || c == '\r') {
        break;
      } else if (c == 0x04) { // Ctrl-D
        throw std::runtime_error("unexpected eof");
      } else if (c == 0x15) { // Ctrl-U
        memset_s(secret_buffer.data(), secret_buffer.size(), 0, secret_buffer.size());
        p = secret_buffer.begin();
      } else if (c == '\b' || c == 0x7F) {
        while (p != secret_buffer.begin()) {
          const UInt8 b = std::exchange(*--p, 0);
          if ((b & 0xC0) != 0x80) {
            break;
          }
        }
      } else {
        if (p == secret_buffer.end()) {
          throw std::runtime_error("secret too long");
        }
        *p++ = static_cast<UInt8>(c);
      }
    }
  }

  write_all(tty_fd, "\n", 1);
  return p - secret_buffer.begin();
}

void add(CFStringRef account, CFStringRef service) {
  const scope_exit clear_secret([]{
    memset_s(secret_buffer.data(), secret_buffer.size(), 0, secret_buffer.size());
  });

  const std::ptrdiff_t size = read_secret("Secret: ");
  cf_pointer<CFDataRef> secret(
      CFDataCreateWithBytesNoCopy(nullptr, secret_buffer.data(), size, kCFAllocatorNull));

  CFErrorRef error = nullptr;
  const cf_pointer<SecAccessControlRef> access_control(
      SecAccessControlCreateWithFlags(
          nullptr,
          kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly,
          kSecAccessControlBiometryCurrentSet,
          &error));
  const cf_pointer<CFErrorRef> owner(error);
  if (!access_control) {
    std::optional<std::string> message;
    if (const auto str = cf_pointer<CFStringRef>(CFErrorCopyDescription(error))) {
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

  const auto query = make_cf_dictionary();
  CFDictionarySetValue(query.get(), kSecClass, kSecClassGenericPassword);
  CFDictionarySetValue(query.get(), kSecUseDataProtectionKeychain, kCFBooleanTrue);
  CFDictionarySetValue(query.get(), kSecAttrAccount, account);
  CFDictionarySetValue(query.get(), kSecAttrService, service);
  CFDictionarySetValue(query.get(), kSecAttrAccessControl, access_control.get());
  CFDictionarySetValue(query.get(), kSecValueData, secret.get());

  const OSStatus status = SecItemAdd(query.get(), nullptr);
  if (status != errSecSuccess) {
    throw std::system_error(status, sec_category(), "failed to SecItemAdd");
  }
}

void del(CFStringRef account, CFStringRef service) {
  const auto query = make_cf_dictionary();
  CFDictionarySetValue(query.get(), kSecClass, kSecClassGenericPassword);
  CFDictionarySetValue(query.get(), kSecUseDataProtectionKeychain, kCFBooleanTrue);
  CFDictionarySetValue(query.get(), kSecAttrAccount, account);
  CFDictionarySetValue(query.get(), kSecAttrService, service);

  const OSStatus status = SecItemDelete(query.get());
  if (status != errSecSuccess) {
    throw std::system_error(status, sec_category(), "failed to SecItemDelete");
  }
}

void get(CFStringRef account, CFStringRef service) {
  const auto query = make_cf_dictionary();
  CFDictionarySetValue(query.get(), kSecClass, kSecClassGenericPassword);
  CFDictionarySetValue(query.get(), kSecUseDataProtectionKeychain, kCFBooleanTrue);
  CFDictionarySetValue(query.get(), kSecAttrAccount, account);
  CFDictionarySetValue(query.get(), kSecAttrService, service);
  CFDictionarySetValue(query.get(), kSecReturnData, kCFBooleanTrue);
  CFDictionarySetValue(query.get(), kSecMatchLimit, kSecMatchLimitOne);

  CFTypeRef result = nullptr;
  const OSStatus status = SecItemCopyMatching(query.get(), &result);
  const cf_pointer<CFTypeRef> owner(result);
  if (status != errSecSuccess) {
    throw std::system_error(status, sec_category(), "failed to SecItemCopyMatching");
  }
  if (!result || CFGetTypeID(result) != CFDataGetTypeID()) {
    throw std::runtime_error("unexpected result from SecItemCopyMatching");
  }

  CFDataRef data = static_cast<CFDataRef>(result);
  write_all(
      STDOUT_FILENO,
      reinterpret_cast<const char*>(CFDataGetBytePtr(data)),
      static_cast<std::size_t>(CFDataGetLength(data)));
}

static constexpr char usage[] = R"(usage:
  keymaster add|del|get <account> <service>
  keymaster help|version
)";

void print_version() {
  const auto version = get_bundle_string(CFSTR("CFBundleShortVersionString"));
  const auto build = get_bundle_string(kCFBundleVersionKey);
  std::cout << "keymaster " << version << " (" << build << ")\n";
}

int main(int argc, char* argv[]) {
  try {
    if (argc < 2) {
      std::cerr << usage;
      return EXIT_FAILURE;
    }

    const std::string_view command(argv[1]);
    if (command == "help" || command == "-h" || command == "--help") {
      std::cerr << usage;
      return EXIT_SUCCESS;
    }
    if (command == "version" || command == "-v" || command == "--version") {
      print_version();
      return EXIT_SUCCESS;
    }

    if (argc < 4 || (command != "add" && command != "del" && command != "get")) {
      std::cerr << usage;
      return EXIT_FAILURE;
    }

    const cf_pointer<CFStringRef> account(
        CFStringCreateWithCString(nullptr, argv[2], kCFStringEncodingUTF8));
    const cf_pointer<CFStringRef> service(
        CFStringCreateWithCString(nullptr, argv[3], kCFStringEncodingUTF8));
    if (!account || !service) {
      throw std::runtime_error("failed to CFStringCreateWithCString");
    }

    if (command == "add") {
      add(account.get(), service.get());
    } else if (command == "del") {
      del(account.get(), service.get());
    } else if (command == "get") {
      get(account.get(), service.get());
    }
    return EXIT_SUCCESS;
  } catch (const std::exception& e) {
    std::cerr << e.what() << "\n";
  } catch (...) {
    std::cerr << "caught unknown exception\n";
  }
  return EXIT_FAILURE;
}
