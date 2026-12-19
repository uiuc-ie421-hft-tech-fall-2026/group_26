#include <chrono>
#include <exception>
#include <iostream>
#include <stdexcept>
#include <string>
#include <thread>

#include <experimental/xrt_ip.h>
#include <xrt/xrt_device.h>

namespace {
constexpr unsigned command = 0x00;
constexpr unsigned status = 0x04;
constexpr unsigned best_bid = 0x08;
constexpr unsigned handler_cycles = 0x0c;
constexpr unsigned retired = 0x10;
constexpr unsigned exit_status = 0x14;
constexpr unsigned elapsed = 0x18;
constexpr unsigned done_bit = 1u << 1;
constexpr unsigned fault_bit = 1u << 2;
} // namespace

int main(int argc, char** argv)
{
    if (argc != 3) {
        std::cerr << "Usage: " << argv[0] << " <device-bdf> <baseline_core.xclbin>\n";
        return 2;
    }

    try {
        xrt::device device{std::string{argv[1]}};
        auto uuid = device.load_xclbin(argv[2]);
        xrt::ip kernel{device, uuid, "baseline_core_kernel"};

        kernel.write_register(command, 1);
        const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
        for (;;) {
            const auto state = kernel.read_register(status);
            if (state & fault_bit)
                throw std::runtime_error("Baseline core reported a memory fault or watchdog timeout");
            if (state & done_bit)
                break;
            if (std::chrono::steady_clock::now() >= deadline)
                throw std::runtime_error("Timed out waiting for kernel completion");
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
        }

        const auto bid = kernel.read_register(best_bid);
        const auto code = kernel.read_register(exit_status);
        const auto cycles = kernel.read_register(handler_cycles);
        const auto instructions = kernel.read_register(retired);
        const auto duration = kernel.read_register(elapsed);
        std::cout << "best_bid=" << bid << " exit=" << code
                  << " handler_cycles=" << cycles << " retired_since_reset=" << instructions
                  << " elapsed_cycles=" << duration << '\n';
        if (bid != 10000 || code != 0 || cycles == 0 || instructions == 0 || duration <= cycles)
            return 1;
        std::cout << "PASS baseline core\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
    return 0;
}
