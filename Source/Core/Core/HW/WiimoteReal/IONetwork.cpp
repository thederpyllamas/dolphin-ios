// Copyright 2026 WiimoteNetBridge Contributors
// SPDX-License-Identifier: GPL-2.0-or-later

#include "Core/HW/WiimoteReal/IONetwork.h"

#ifdef IPHONEOS
#include <arpa/inet.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>

#include <algorithm>
#include <chrono>
#include <cstring>
#include <thread>

#include "Common/Config/Config.h"
#include "Common/Logging/Log.h"
#include "Common/Thread.h"
#include "Core/Config/MainSettings.h"

namespace WiimoteReal
{
namespace
{
std::mutex s_observer_mutex;
std::vector<IWiimoteNetObserver*> s_observers;

void NotifyDiscovery(const std::string& ip, const ::WiimoteNet::DiscoveryBeacon& beacon)
{
  std::lock_guard lk(s_observer_mutex);
  for (auto* obs : s_observers)
    obs->OnDiscoveryHostFound(ip, beacon);
}

void NotifyConnState(bool connected, const std::string& ip)
{
  std::lock_guard lk(s_observer_mutex);
  for (auto* obs : s_observers)
    obs->OnConnectionStateChanged(connected, ip);
}

void NotifySlotStatus(uint8_t slot, const ::WiimoteNet::SlotStatusPayload& st)
{
  std::lock_guard lk(s_observer_mutex);
  for (auto* obs : s_observers)
    obs->OnSlotStatusUpdated(slot, st);
}

uint64_t NowMicros()
{
  return static_cast<uint64_t>(std::chrono::duration_cast<std::chrono::microseconds>(
                                   std::chrono::steady_clock::now().time_since_epoch())
                                   .count());
}

void CloseFd(int& fd)
{
  if (fd >= 0)
  {
    ::close(fd);
    fd = -1;
  }
}

class NetworkTransport
{
public:
  static NetworkTransport& Instance()
  {
    static NetworkTransport inst;
    return inst;
  }

  void EnsureStarted()
  {
    if (!Config::Get(Config::MAIN_WIIMOTE_NET_ENABLED))
    {
      Stop();
      return;
    }
    if (m_running.exchange(true))
      return;
    m_thread = std::thread(&NetworkTransport::ThreadFunc, this);
  }

  void Stop()
  {
    if (!m_running.exchange(false))
      return;
    if (m_thread.joinable())
      m_thread.join();
    Disconnect();
  }

  bool IsConnected() const { return m_connected.load(); }

  void RegisterSlotInstance(uint8_t slot, WiimoteNet* wm)
  {
    std::lock_guard lk(m_slots_mutex);
    if (slot < ::WiimoteNet::MAX_SLOTS)
      m_active_slots[slot] = wm;
  }

  void UnregisterSlotInstance(uint8_t slot, WiimoteNet* wm)
  {
    std::lock_guard lk(m_slots_mutex);
    if (slot < ::WiimoteNet::MAX_SLOTS && m_active_slots[slot] == wm)
      m_active_slots[slot] = nullptr;
  }

  void CollectNewSlots(std::vector<Wiimote*>& out)
  {
    std::lock_guard lk(m_slots_mutex);
    for (uint8_t i = 0; i < ::WiimoteNet::MAX_SLOTS; ++i)
    {
      if (!m_slot_status[i].connected)
        continue;
      const std::string id = "WiimoteNet/" + std::to_string(i);
      if (!IsNewWiimote(id))
        continue;
      if (m_active_slots[i] == nullptr)
        out.push_back(new WiimoteNet(i));
    }
  }

  bool SendOutputReport(uint8_t slot, const u8* buf, size_t len)
  {
    if (!m_connected.load() || slot >= ::WiimoteNet::MAX_SLOTS || !buf || len < 2)
      return false;

    const uint8_t rid = buf[1];
    if (rid == 0x18 && !Config::Get(Config::MAIN_WIIMOTE_ENABLE_SPEAKER))
      return true;

    if (::WiimoteNet::IsRealtimeOutputReport(rid))
    {
      std::lock_guard lk(m_send_mutex);
      if (m_udp_fd < 0)
        return false;

      ::WiimoteNet::UdpRtOutPacket pkt{};
      pkt.header.type = static_cast<uint8_t>(::WiimoteNet::MsgType::HidRtOut);
      pkt.header.slot = slot;
      pkt.header.payload_len = sizeof(::WiimoteNet::UdpRtOutPacket) - sizeof(::WiimoteNet::PacketHeader);
      pkt.session_id = m_session_id;
      pkt.seq = ++m_tx_seq[slot];
      pkt.report_len =
          static_cast<uint8_t>(std::min<size_t>(len, ::WiimoteNet::MAX_HID_PAYLOAD));
      std::memcpy(pkt.report, buf, pkt.report_len);

      sockaddr_in peer{};
      peer.sin_family = AF_INET;
      peer.sin_addr.s_addr = m_peer_addr;
      peer.sin_port = htons(m_udp_port);

      ::sendto(m_udp_fd, &pkt, sizeof(pkt), 0, reinterpret_cast<const sockaddr*>(&peer),
               sizeof(peer));
      return true;
    }

    ::WiimoteNet::HidCtrlPayload p{};
    p.report_len = static_cast<uint8_t>(std::min<size_t>(len, ::WiimoteNet::MAX_HID_PAYLOAD));
    std::memcpy(p.report, buf, p.report_len);
    return SendTcpPacket(static_cast<uint8_t>(::WiimoteNet::MsgType::HidCtrlOut), slot, &p,
                         sizeof(p));
  }

private:
  NetworkTransport() = default;
  ~NetworkTransport() { Stop(); }

  bool SendTcpPacket(uint8_t type, uint8_t slot, const void* payload, uint16_t len)
  {
    std::lock_guard lk(m_send_mutex);
    if (m_tcp_fd < 0)
      return false;

    ::WiimoteNet::PacketHeader hdr;
    hdr.type = type;
    hdr.slot = slot;
    hdr.payload_len = len;

    std::vector<uint8_t> buf(sizeof(hdr) + len);
    std::memcpy(buf.data(), &hdr, sizeof(hdr));
    if (len > 0 && payload)
      std::memcpy(buf.data() + sizeof(hdr), payload, len);

    size_t sent = 0;
    while (sent < buf.size())
    {
      const ssize_t n = ::send(m_tcp_fd, buf.data() + sent, buf.size() - sent, 0);
      if (n <= 0)
        return false;
      sent += static_cast<size_t>(n);
    }
    return true;
  }

  void Disconnect()
  {
    const bool was = m_connected.exchange(false);
    {
      std::lock_guard lk(m_send_mutex);
      CloseFd(m_tcp_fd);
      CloseFd(m_udp_fd);
      m_tcp_rx_buf.clear();
      m_tx_seq.fill(0);
      m_rx_last_seq.fill(0);
    }
    {
      std::lock_guard lk(m_slots_mutex);
      for (uint8_t i = 0; i < ::WiimoteNet::MAX_SLOTS; ++i)
      {
        m_slot_status[i] = ::WiimoteNet::SlotStatusPayload{};
        if (m_active_slots[i])
          m_active_slots[i]->NotifyDisconnected();
      }
    }
    if (was)
      NotifyConnState(false, {});
  }

  bool TryConnect(const std::string& host, uint16_t tcp_port)
  {
    if (host.empty())
      return false;

    sockaddr_in addr{};
    addr.sin_family = AF_INET;
    addr.sin_port = htons(tcp_port);
    if (::inet_pton(AF_INET, host.c_str(), &addr.sin_addr) != 1)
      return false;

    int tcp_fd = ::socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (tcp_fd < 0)
      return false;

    int nodelay = 1;
    ::setsockopt(tcp_fd, IPPROTO_TCP, TCP_NODELAY, &nodelay, sizeof(nodelay));

    if (::connect(tcp_fd, reinterpret_cast<const sockaddr*>(&addr), sizeof(addr)) != 0)
    {
      ::close(tcp_fd);
      return false;
    }

    int udp_fd = ::socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (udp_fd < 0)
    {
      ::close(tcp_fd);
      return false;
    }
    ::fcntl(tcp_fd, F_SETFL, O_NONBLOCK);
    ::fcntl(udp_fd, F_SETFL, O_NONBLOCK);

    {
      std::lock_guard lk(m_send_mutex);
      m_tcp_fd = tcp_fd;
      m_udp_fd = udp_fd;
      m_peer_addr = addr.sin_addr.s_addr;
      m_udp_port = ::WiimoteNet::DEFAULT_UDP_PORT;
    }

    ::WiimoteNet::HelloPayload hello{};
    hello.client_caps = ::WiimoteNet::CLIENT_CAP_RAW_HID_23B |
                        (Config::Get(Config::MAIN_WIIMOTE_ENABLE_SPEAKER) ?
                             ::WiimoteNet::CLIENT_CAP_SPEAKER_AUDIO :
                             0u);
    std::snprintf(hello.client_name, sizeof(hello.client_name), "DolphinClient");
    SendTcpPacket(static_cast<uint8_t>(::WiimoteNet::MsgType::Hello), ::WiimoteNet::SLOT_SESSION,
                  &hello, sizeof(hello));

    m_connected.store(true);
    NotifyConnState(true, host);
    return true;
  }

  void HandleTcpData()
  {
    uint8_t tmp[2048];
    const ssize_t n = ::recv(m_tcp_fd, tmp, sizeof(tmp), 0);
    if (n <= 0)
    {
      if (n == 0 || (errno != EAGAIN && errno != EWOULDBLOCK))
        Disconnect();
      return;
    }

    m_tcp_rx_buf.insert(m_tcp_rx_buf.end(), tmp, tmp + n);
    while (m_tcp_rx_buf.size() >= sizeof(::WiimoteNet::PacketHeader))
    {
      ::WiimoteNet::PacketHeader hdr{};
      std::memcpy(&hdr, m_tcp_rx_buf.data(), sizeof(hdr));
      if (hdr.magic != ::WiimoteNet::PROTOCOL_MAGIC || hdr.version != ::WiimoteNet::PROTOCOL_VERSION)
      {
        Disconnect();
        return;
      }
      const size_t total = sizeof(hdr) + hdr.payload_len;
      if (m_tcp_rx_buf.size() < total)
        break;

      const uint8_t* payload = m_tcp_rx_buf.data() + sizeof(hdr);
      switch (static_cast<::WiimoteNet::MsgType>(hdr.type))
      {
      case ::WiimoteNet::MsgType::HelloAck:
        if (hdr.payload_len >= sizeof(::WiimoteNet::HelloAckPayload))
        {
          ::WiimoteNet::HelloAckPayload ack{};
          std::memcpy(&ack, payload, sizeof(ack));
          m_session_id = ack.session_id;
          // Kick UDP NAT hole-punching
          for (uint8_t s = 0; s < ::WiimoteNet::MAX_SLOTS; ++s)
          {
            const uint8_t ping_rumble[3] = {0xA2, 0x10, 0x00};
            SendOutputReport(s, ping_rumble, sizeof(ping_rumble));
          }
        }
        break;

      case ::WiimoteNet::MsgType::Ping:
        if (hdr.payload_len >= sizeof(::WiimoteNet::PingPongPayload))
          SendTcpPacket(static_cast<uint8_t>(::WiimoteNet::MsgType::Pong), ::WiimoteNet::SLOT_SESSION,
                        payload, sizeof(::WiimoteNet::PingPongPayload));
        break;

      case ::WiimoteNet::MsgType::SlotStatus:
        if (hdr.slot < ::WiimoteNet::MAX_SLOTS &&
            hdr.payload_len >= sizeof(::WiimoteNet::SlotStatusPayload))
        {
          ::WiimoteNet::SlotStatusPayload st{};
          std::memcpy(&st, payload, sizeof(st));
          {
            std::lock_guard lk(m_slots_mutex);
            m_slot_status[hdr.slot] = st;
            if (!st.connected && m_active_slots[hdr.slot])
              m_active_slots[hdr.slot]->NotifyDisconnected();
          }
          NotifySlotStatus(hdr.slot, st);
        }
        break;

      case ::WiimoteNet::MsgType::HidCtrlIn:
        if (hdr.slot < ::WiimoteNet::MAX_SLOTS &&
            hdr.payload_len >= sizeof(::WiimoteNet::HidCtrlPayload))
        {
          ::WiimoteNet::HidCtrlPayload p{};
          std::memcpy(&p, payload, sizeof(p));
          std::lock_guard lk(m_slots_mutex);
          if (m_active_slots[hdr.slot] && p.report_len > 0)
            m_active_slots[hdr.slot]->PushIncomingReport(p.report, p.report_len);
        }
        break;

      default:
        break;
      }

      m_tcp_rx_buf.erase(m_tcp_rx_buf.begin(), m_tcp_rx_buf.begin() + total);
    }
  }

  void HandleUdpData()
  {
    uint8_t buf[256];
    const ssize_t n = ::recvfrom(m_udp_fd, buf, sizeof(buf), 0, nullptr, nullptr);
    if (n < static_cast<ssize_t>(sizeof(::WiimoteNet::UdpRtInPacket)))
      return;

    ::WiimoteNet::UdpRtInPacket pkt{};
    std::memcpy(&pkt, buf, sizeof(pkt));
    if (pkt.header.magic != ::WiimoteNet::PROTOCOL_MAGIC ||
        pkt.header.type != static_cast<uint8_t>(::WiimoteNet::MsgType::HidRtIn) ||
        pkt.header.slot >= ::WiimoteNet::MAX_SLOTS)
    {
      return;
    }

    const uint8_t slot = pkt.header.slot;
    if (!::WiimoteNet::IsSeqNewer(pkt.seq, m_rx_last_seq[slot]))
      return;
    m_rx_last_seq[slot] = pkt.seq;

    std::lock_guard lk(m_slots_mutex);
    if (m_active_slots[slot] && pkt.report_len > 0)
      m_active_slots[slot]->PushIncomingReport(pkt.report, pkt.report_len);
  }

  std::string WaitForDiscoveryBeacon()
  {
    int fd = ::socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (fd < 0)
      return {};

    int reuse = 1;
    ::setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &reuse, sizeof(reuse));
    sockaddr_in bind_addr{};
    bind_addr.sin_family = AF_INET;
    bind_addr.sin_addr.s_addr = INADDR_ANY;
    bind_addr.sin_port = htons(::WiimoteNet::DEFAULT_DISCOVERY_PORT);
    if (::bind(fd, reinterpret_cast<const sockaddr*>(&bind_addr), sizeof(bind_addr)) != 0)
    {
      ::close(fd);
      return {};
    }

    pollfd pfd{fd, POLLIN, 0};
    std::string found_ip;
    if (::poll(&pfd, 1, 500) > 0 && (pfd.revents & POLLIN))
    {
      ::WiimoteNet::DiscoveryBeacon beacon{};
      sockaddr_in from{};
      socklen_t from_len = sizeof(from);
      if (::recvfrom(fd, &beacon, sizeof(beacon), 0, reinterpret_cast<sockaddr*>(&from),
                     &from_len) == sizeof(beacon) &&
          beacon.magic == ::WiimoteNet::PROTOCOL_MAGIC)
      {
        char ip[INET_ADDRSTRLEN] = {};
        ::inet_ntop(AF_INET, &from.sin_addr, ip, sizeof(ip));
        found_ip = ip;
        m_udp_port = beacon.udp_data_port;
        NotifyDiscovery(found_ip, beacon);
      }
    }
    ::close(fd);
    return found_ip;
  }

  void ThreadFunc()
  {
    Common::SetCurrentThreadName("WiimoteNet Transport");
    auto last_rx = std::chrono::steady_clock::now();

    while (m_running.load())
    {
      if (!m_connected.load())
      {
        std::string host = Config::Get(Config::MAIN_WIIMOTE_NET_HOST);
        uint16_t port = static_cast<uint16_t>(Config::Get(Config::MAIN_WIIMOTE_NET_PORT));
        if (host.empty() && Config::Get(Config::MAIN_WIIMOTE_NET_AUTO_DISCOVER))
          host = WaitForDiscoveryBeacon();

        if (!host.empty() && TryConnect(host, port))
        {
          last_rx = std::chrono::steady_clock::now();
          continue;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(500));
        continue;
      }

      pollfd fds[2] = {
          {m_tcp_fd, POLLIN, 0},
          {m_udp_fd, POLLIN, 0},
      };
      const int ret = ::poll(fds, 2, 20);
      const auto now = std::chrono::steady_clock::now();

      if (ret > 0)
      {
        if (fds[0].revents & (POLLIN | POLLHUP | POLLERR))
        {
          HandleTcpData();
          last_rx = now;
        }
        if (m_connected.load() && (fds[1].revents & POLLIN))
        {
          HandleUdpData();
          last_rx = now;
        }
      }

      if (m_connected.load() &&
          now - last_rx >= std::chrono::milliseconds(::WiimoteNet::HEARTBEAT_TIMEOUT_MS))
      {
        Disconnect();
      }
    }
  }

  std::atomic<bool> m_running{false};
  std::atomic<bool> m_connected{false};
  std::thread m_thread;

  std::mutex m_send_mutex;
  int m_tcp_fd = -1;
  int m_udp_fd = -1;
  uint32_t m_peer_addr = 0;
  uint16_t m_udp_port = ::WiimoteNet::DEFAULT_UDP_PORT;
  uint32_t m_session_id = 0;
  std::vector<uint8_t> m_tcp_rx_buf;
  std::array<uint32_t, ::WiimoteNet::MAX_SLOTS> m_tx_seq{};
  std::array<uint32_t, ::WiimoteNet::MAX_SLOTS> m_rx_last_seq{};

  std::mutex m_slots_mutex;
  std::array<::WiimoteNet::SlotStatusPayload, ::WiimoteNet::MAX_SLOTS> m_slot_status{};
  std::array<WiimoteNet*, ::WiimoteNet::MAX_SLOTS> m_active_slots{};
};
}  // namespace

void RegisterWiimoteNetObserver(IWiimoteNetObserver* observer)
{
  std::lock_guard lk(s_observer_mutex);
  if (observer && std::ranges::find(s_observers, observer) == s_observers.end())
    s_observers.push_back(observer);
}

void UnregisterWiimoteNetObserver(IWiimoteNetObserver* observer)
{
  std::lock_guard lk(s_observer_mutex);
  std::erase(s_observers, observer);
}

WiimoteNet::WiimoteNet(uint8_t slot) : m_net_slot(slot)
{
  NetworkTransport::Instance().RegisterSlotInstance(m_net_slot, this);
}

WiimoteNet::~WiimoteNet()
{
  Shutdown();
  NetworkTransport::Instance().UnregisterSlotInstance(m_net_slot, this);
}

std::string WiimoteNet::GetId() const
{
  return "WiimoteNet/" + std::to_string(m_net_slot);
}

bool WiimoteNet::IsConnected() const
{
  return m_connected.load() && NetworkTransport::Instance().IsConnected();
}

bool WiimoteNet::ConnectInternal()
{
  if (!NetworkTransport::Instance().IsConnected())
    return false;
  m_connected.store(true);
  return true;
}

void WiimoteNet::DisconnectInternal()
{
  m_connected.store(false);
  m_rx_or_wakeup_event.Set();
}

void WiimoteNet::NotifyDisconnected()
{
  m_connected.store(false);
  m_rx_or_wakeup_event.Set();
}

void WiimoteNet::IOWakeup()
{
  m_rx_or_wakeup_event.Set();
}

void WiimoteNet::PushIncomingReport(const uint8_t* data, size_t len)
{
  if (!data || len == 0)
    return;
  Report rpt(data, data + std::min<size_t>(len, MAX_PAYLOAD));
  {
    std::lock_guard lk(m_rx_mutex);
    if (m_rx_queue.size() > 32)
      m_rx_queue.pop_front();
    m_rx_queue.push_back(std::move(rpt));
  }
  m_rx_or_wakeup_event.Set();
}

int WiimoteNet::IORead(u8* buf)
{
  if (!IsConnected())
    return 0;

  {
    std::lock_guard lk(m_rx_mutex);
    if (!m_rx_queue.empty())
    {
      const Report rpt = std::move(m_rx_queue.front());
      m_rx_queue.pop_front();
      std::memcpy(buf, rpt.data(), rpt.size());
      return static_cast<int>(rpt.size());
    }
  }

  // Wait briefly so Write() on the same thread is never starved.
  m_rx_or_wakeup_event.WaitFor(std::chrono::milliseconds(15));
  return -1;
}

int WiimoteNet::IOWrite(u8 const* buf, size_t len)
{
  if (!IsConnected())
    return 0;
  return NetworkTransport::Instance().SendOutputReport(m_net_slot, buf, len) ?
             static_cast<int>(len) :
             0;
}

WiimoteScannerNetwork::WiimoteScannerNetwork() = default;
WiimoteScannerNetwork::~WiimoteScannerNetwork() = default;

bool WiimoteScannerNetwork::IsReady() const
{
  return Config::Get(Config::MAIN_WIIMOTE_NET_ENABLED);
}

void WiimoteScannerNetwork::FindWiimotes(std::vector<Wiimote*>& wiimotes, Wiimote*& /*board*/)
{
  NetworkTransport::Instance().EnsureStarted();
  if (NetworkTransport::Instance().IsConnected())
    NetworkTransport::Instance().CollectNewSlots(wiimotes);
}

void WiimoteScannerNetwork::Update()
{
  NetworkTransport::Instance().EnsureStarted();
}

void WiimoteScannerNetwork::RequestStopSearching()
{
}

}  // namespace WiimoteReal

#else

namespace WiimoteReal
{
void RegisterWiimoteNetObserver(IWiimoteNetObserver*) {}
void UnregisterWiimoteNetObserver(IWiimoteNetObserver*) {}
WiimoteNet::WiimoteNet(uint8_t slot) : m_net_slot(slot) {}
WiimoteNet::~WiimoteNet() = default;
std::string WiimoteNet::GetId() const { return {}; }
bool WiimoteNet::IsConnected() const { return false; }
void WiimoteNet::PushIncomingReport(const uint8_t*, size_t) {}
void WiimoteNet::NotifyDisconnected() {}
bool WiimoteNet::ConnectInternal() { return false; }
void WiimoteNet::DisconnectInternal() {}
void WiimoteNet::IOWakeup() {}
int WiimoteNet::IORead(u8*) { return 0; }
int WiimoteNet::IOWrite(u8 const*, size_t) { return 0; }
WiimoteScannerNetwork::WiimoteScannerNetwork() = default;
WiimoteScannerNetwork::~WiimoteScannerNetwork() = default;
bool WiimoteScannerNetwork::IsReady() const { return false; }
void WiimoteScannerNetwork::FindWiimotes(std::vector<Wiimote*>&, Wiimote*&) {}
void WiimoteScannerNetwork::Update() {}
void WiimoteScannerNetwork::RequestStopSearching() {}
}  // namespace WiimoteReal

#endif
