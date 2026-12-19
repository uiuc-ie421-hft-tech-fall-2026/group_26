#include <chrono>
#include <cstdint>
#include <exception>
#include <filesystem>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <iterator>
#include <stdexcept>
#include <string>
#include <thread>
#include <vector>

#include <xrt/xrt_device.h>
#include <xrt/experimental/xrt_ip.h>

namespace {
constexpr unsigned command = 0x00, status = 0x04, rx_length = 0x08, tx_length = 0x0c;
constexpr unsigned feed_fault = 0x10, exit_status = 0x14, ingress_lo = 0x20, launch_lo = 0x28;
constexpr unsigned cpu_fault = 0x30, cpu_fault_pc = 0x34, cpu_fault_value = 0x38;
constexpr unsigned rx_base = 0x0800, tx_base = 0x1000;
constexpr unsigned start = 1, reset = 2, submit = 3, release_tx = 4;
constexpr unsigned running_armed = 0x03, tx_full = 0x10, finished = 0x20, fault_mask = 0xc0;

void wait_status(const xrt::ip& kernel, unsigned mask, const char* message)
{
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(5);
    for (;;) {
        const auto state = kernel.read_register(status);
        if (state & fault_mask) {
            std::cerr << "feed_fault=" << kernel.read_register(feed_fault)
                      << " cpu_fault=" << kernel.read_register(cpu_fault)
                      << " pc=0x" << std::hex << kernel.read_register(cpu_fault_pc)
                      << " value=0x" << kernel.read_register(cpu_fault_value) << std::dec << '\n';
            throw std::runtime_error("NettSend reported a fault");
        }
        if ((state & mask) == mask)
            return;
        if (std::chrono::steady_clock::now() >= deadline)
            throw std::runtime_error(message);
        std::this_thread::sleep_for(std::chrono::microseconds(100));
    }
}

void send_frame(xrt::ip& kernel, const std::filesystem::path& path)
{
    std::ifstream input(path, std::ios::binary);
    if (!input)
        throw std::runtime_error("Could not read " + path.string());
    const std::vector<std::uint8_t> bytes{std::istreambuf_iterator<char>{input}, {}};
    if (bytes.empty() || bytes.size() > 1514)
        throw std::runtime_error("Frame length is outside the RX aperture");

    for (std::size_t offset = 0; offset < bytes.size(); offset += 4) {
        std::uint32_t word = 0;
        for (unsigned lane = 0; lane < 4 && offset + lane < bytes.size(); ++lane)
            word |= std::uint32_t{bytes[offset + lane]} << (8 * lane);
        kernel.write_register(rx_base + offset, word);
    }
    kernel.write_register(rx_length, bytes.size());
    kernel.write_register(command, submit);
}

std::uint64_t read_timestamp(const xrt::ip& kernel, unsigned offset)
{
    const auto lo = kernel.read_register(offset);
    const auto hi = kernel.read_register(offset + 4);
    return (std::uint64_t{hi} << 32) | lo;
}

std::uint64_t capture_ticket(xrt::ip& kernel, std::ostream& output)
{
    wait_status(kernel, tx_full, "Timed out waiting for a captured ticket");
    const auto length = kernel.read_register(tx_length);
    if (length != 98)
        throw std::runtime_error("Wrong TX frame length");
    const auto ingress = read_timestamp(kernel, ingress_lo);
    const auto launch = read_timestamp(kernel, launch_lo);
    if (launch <= ingress)
        throw std::runtime_error("Invalid ingress/launch timestamps");

    output << launch << ' ' << ingress << ' ' << std::hex << std::setfill('0');
    for (unsigned offset = 0; offset < length; offset += 4) {
        const auto word = kernel.read_register(tx_base + offset);
        for (unsigned lane = 0; lane < 4 && offset + lane < length; ++lane)
            output << std::setw(2) << ((word >> (8 * lane)) & 0xff);
    }
    output << std::dec << '\n';
    kernel.write_register(command, release_tx);
    return launch - ingress;
}
} // namespace

int main(int argc, char** argv)
{
    if (argc != 4) {
        std::cerr << "Usage: " << argv[0] << " <device-bdf> <nettsend_u55c.xclbin> <fixture-dir>\n";
        return 2;
    }

    try {
        const std::filesystem::path directory{argv[3]};
        xrt::device device{std::string{argv[1]}};
        const auto uuid = device.load_xclbin(argv[2]);
        xrt::ip kernel{device, uuid, "nettsend_u55c_kernel"};

        std::ofstream output(directory / "tickets.txt");
        if (!output)
            throw std::runtime_error("Could not open ticket output");
        kernel.write_register(command, reset);
        kernel.write_register(command, start);
        wait_status(kernel, running_armed, "Timed out waiting for firmware to arm");
        send_frame(kernel, directory / "orders.bin");
        const auto first_ticket_cycles = capture_ticket(kernel, output);
        capture_ticket(kernel, output);
        send_frame(kernel, directory / "end.bin");
        wait_status(kernel, finished, "Timed out waiting for firmware exit");
        if (kernel.read_register(exit_status) != 0)
            throw std::runtime_error("NettSend replay firmware returned an error");
        output.close();
        if (!output)
            throw std::runtime_error("Could not save ticket output");
        std::cout << "Captured two tickets in " << (directory / "tickets.txt") << '\n';
        std::cout << "First ticket, RX SOP to TX SOP: " << first_ticket_cycles << " cycles\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
