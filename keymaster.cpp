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

class sec_error_category final : public std::error_category {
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
  // memset_sは非同期シグナル安全ではないので自前でクリアする。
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
    ssize_t result = write(fd, data, size);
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

  scope_exit close_tty([]{
    close(tty_fd);
    tty_fd = -1;
  });

  if (tcgetattr(tty_fd, &term_saver) == -1) {
    throw std::system_error(errno, std::system_category(), "failed to tcgetattr");
  }

  auto p = secret_buffer.begin();

  {
    static constexpr int signals_to_handle[] = {
      SIGHUP, SIGINT, SIGQUIT, SIGPIPE, SIGALRM, SIGTERM, SIGTSTP, SIGTTIN, SIGTTOU, SIGUSR1, SIGUSR2,
    };

    std::vector<struct sigaction> signal_savers;
    scope_exit restore_signal_handlers([&]{
      for (std::size_t i = 0; i < signal_savers.size(); ++i) {
        sigaction(signals_to_handle[i], &signal_savers[i], nullptr);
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
      signal_savers.push_back(saver);
    }

    struct termios term = term_saver;
    term.c_lflag &= ~static_cast<tcflag_t>(ECHO | ECHONL | ICANON);
    term.c_cc[VMIN] = 1;
    term.c_cc[VTIME] = 0;
    if (tcsetattr(tty_fd, TCSAFLUSH, &term) == -1) {
      throw std::system_error(errno, std::system_category(), "failed to tcsetattr");
    }
    scope_exit restore_terminal([]{ tcsetattr(tty_fd, TCSAFLUSH, &term_saver); });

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
          if (b < 0x80 || 0xBF < b) {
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
  scope_exit clear_secret([]{
    memset_s(secret_buffer.data(), secret_buffer.size(), 0, secret_buffer.size());
  });
  std::ptrdiff_t size = read_secret("Secret: ");

  std::unique_ptr<std::remove_pointer_t<CFDataRef>, cf_deleter> secret(
      CFDataCreateWithBytesNoCopy(nullptr, secret_buffer.data(), size, kCFAllocatorNull));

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
  CFDictionarySetValue(query.get(), kSecAttrAccount, account);
  CFDictionarySetValue(query.get(), kSecAttrService, service);
  CFDictionarySetValue(query.get(), kSecAttrAccessControl, access_control.get());
  CFDictionarySetValue(query.get(), kSecValueData, secret.get());

  OSStatus status = SecItemAdd(query.get(), nullptr);
  if (status != errSecSuccess) {
    throw std::system_error(status, sec_category(), "failed to SecItemAdd");
  }
}

void del(CFStringRef account, CFStringRef service) {
  cf_dictionary_t query = make_cf_dictionary();
  CFDictionarySetValue(query.get(), kSecClass, kSecClassGenericPassword);
  CFDictionarySetValue(query.get(), kSecUseDataProtectionKeychain, kCFBooleanTrue);
  CFDictionarySetValue(query.get(), kSecAttrAccount, account);
  CFDictionarySetValue(query.get(), kSecAttrService, service);

  OSStatus status = SecItemDelete(query.get());
  if (status != errSecSuccess) {
    throw std::system_error(status, sec_category(), "failed to SecItemDelete");
  }
}

void get(CFStringRef account, CFStringRef service) {
  cf_dictionary_t query = make_cf_dictionary();
  CFDictionarySetValue(query.get(), kSecClass, kSecClassGenericPassword);
  CFDictionarySetValue(query.get(), kSecUseDataProtectionKeychain, kCFBooleanTrue);
  CFDictionarySetValue(query.get(), kSecAttrAccount, account);
  CFDictionarySetValue(query.get(), kSecAttrService, service);
  CFDictionarySetValue(query.get(), kSecReturnData, kCFBooleanTrue);
  CFDictionarySetValue(query.get(), kSecMatchLimit, kSecMatchLimitOne);

  CFTypeRef result = nullptr;
  OSStatus status = SecItemCopyMatching(query.get(), &result);
  scope_exit release_result([&]{ if (result) CFRelease(result); });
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
