#include <chrono>
#include <cstdint>
#include <exception>
#include <iostream>
#include <stdexcept>
#include <string>
#include <thread>

#include <xrt/experimental/xrt_ip.h>
#include <xrt/xrt_device.h>

namespace {
using namespace std::chrono_literals;

constexpr unsigned command = 0x00, status = 0x04, rx_frames = 0x10, tx_frames = 0x14;
constexpr unsigned feed_fault = 0x18, cpu_fault = 0x1c, cpu_fault_pc = 0x20;
constexpr unsigned exit_status = 0x24, ingress_lo = 0x28, launch_lo = 0x30;
constexpr unsigned start = 1, reset = 2, running = 0x01, armed = 0x02, finished = 0x08, fault_mask = 0x30;

// VNx exposes the CMAC PG203 register map. Use the lab-selected FEC mode.
void wait_link(xrt::ip& cmac, bool rs_fec)
{
    constexpr unsigned reset = 0x0004, rx_status = 0x0204;
    constexpr unsigned fec_indication = 0x1000, fec_enable = 0x107c;
    cmac.write_register(fec_enable, rs_fec ? 3 : 0);
    cmac.write_register(fec_indication, rs_fec ? 7 : 0);
    cmac.write_register(reset, 0xc0000000);
    cmac.write_register(reset, 0);

    const auto deadline = std::chrono::steady_clock::now() + 15s;
    do {
        (void)cmac.read_register(rx_status);
        const auto state = cmac.read_register(rx_status);
        if ((state & 0x03) == 0x03) {
            std::cout << "CMAC RX link up and aligned, RS-FEC " << (rs_fec ? "on" : "off") << '\n';
            return;
        }
        std::this_thread::sleep_for(100ms);
    } while (std::chrono::steady_clock::now() < deadline);
    throw std::runtime_error("CMAC RX link did not align. Check QSFP port, media, peer speed and FEC.");
}

void wait_status(const xrt::ip& kernel, unsigned mask, std::chrono::seconds timeout, const char* message)
{
    const auto deadline = std::chrono::steady_clock::now() + timeout;
    do {
        const auto state = kernel.read_register(status);
        if (state & fault_mask) {
            std::cerr << "feed_fault=" << kernel.read_register(feed_fault)
                      << " cpu_fault=" << kernel.read_register(cpu_fault)
                      << " pc=0x" << std::hex << kernel.read_register(cpu_fault_pc) << std::dec << '\n';
            throw std::runtime_error("NettSend reported a fault");
        }
        if ((state & mask) == mask)
            return;
        std::this_thread::sleep_for(1ms);
    } while (std::chrono::steady_clock::now() < deadline);
    throw std::runtime_error(message);
}

std::uint64_t read_timestamp(const xrt::ip& kernel, unsigned offset)
{
    const auto low = kernel.read_register(offset);
    const auto high = kernel.read_register(offset + 4);
    return (std::uint64_t{high} << 32) | low;
}
} // namespace

int main(int argc, char** argv)
{
    if (argc != 5 || (std::string{argv[3]} != "0" && std::string{argv[3]} != "1") ||
        (std::string{argv[4]} != "rs" && std::string{argv[4]} != "off")) {
        std::cerr << "Usage: " << argv[0] << " <device-bdf> <xclbin> <0|1> <rs|off>\n";
        return 2;
    }

    try {
        xrt::device device{std::string{argv[1]}};
        const auto uuid = device.load_xclbin(argv[2]);
        const std::string cmac_name = std::string{"cmac_"} + argv[3];
        xrt::ip cmac{device, uuid, cmac_name + ":{" + cmac_name + "}"};
        xrt::ip kernel{device, uuid, "nettsend_cmac_kernel:{nettsend_cmac_kernel_1}"};

        wait_link(cmac, std::string{argv[4]} == "rs");
        if (kernel.read_register(status) & running) {
            kernel.write_register(command, reset);
            if (kernel.read_register(status) & running)
                throw std::runtime_error("Previous run is still active and could not be reset");
        }
        kernel.write_register(command, start);
        wait_status(kernel, running | armed, 5s, "Timed out waiting for NettSend to arm");
        std::cout << "NettSend armed. Send the test frames on the cabled interface." << std::endl;
        wait_status(kernel, finished, 90s, "Timed out waiting for the feed's end packet");

        const auto received = kernel.read_register(rx_frames);
        const auto sent = kernel.read_register(tx_frames);
        const auto result = kernel.read_register(exit_status);
        std::cout << "RX frames forwarded=" << received << " TX frames accepted by CMAC=" << sent
                  << " firmware exit=" << result << '\n';
        // RX counts background traffic forwarded to the parser while armed.
        if (received < 2 || sent != 2 || result != 0)
            throw std::runtime_error("Unexpected frame counts or firmware exit status");

        const auto ingress = read_timestamp(kernel, ingress_lo);
        const auto launch = read_timestamp(kernel, launch_lo);
        if (launch <= ingress)
            throw std::runtime_error("Invalid first-ticket timestamps");
        std::cout << "First ticket from app RX SOP to CMAC TX SOP: " << launch - ingress << " cycles\n";
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
