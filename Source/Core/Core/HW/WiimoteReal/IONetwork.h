// Copyright 2026 WiimoteNetBridge Contributors
// SPDX-License-Identifier: GPL-2.0-or-later

#pragma once

#include <array>
#include <atomic>
#include <cstdint>
#include <deque>
#include <mutex>
#include <string>
#include <vector>

#include "Common/Event.h"
#include "Core/HW/WiimoteReal/WiimoteNetProtocol.h"
#include "Core/HW/WiimoteReal/WiimoteReal.h"

namespace WiimoteReal
{
// Clean C++ observer hook for Phase 2 Swift/Objective-C++ frontend integration.
class IWiimoteNetObserver
{
public:
  virtual ~IWiimoteNetObserver() = default;
  virtual void OnDiscoveryHostFound(const std::string& host_ip,
                                    const ::WiimoteNet::DiscoveryBeacon& beacon) = 0;
  virtual void OnConnectionStateChanged(bool connected, const std::string& host_ip,
                                        const std::string& status_msg) = 0;
  virtual void OnSlotStatusUpdated(uint8_t slot, const ::WiimoteNet::SlotStatusPayload& status) = 0;
};

void RegisterWiimoteNetObserver(IWiimoteNetObserver* observer);
void UnregisterWiimoteNetObserver(IWiimoteNetObserver* observer);

class WiimoteNet final : public Wiimote
{
public:
  explicit WiimoteNet(uint8_t slot);
  ~WiimoteNet() override;

  std::string GetId() const override;
  bool IsConnected() const override;

  void PushIncomingReport(const uint8_t* data, size_t len);
  void NotifyDisconnected();

protected:
  bool ConnectInternal() override;
  void DisconnectInternal() override;
  void IOWakeup() override;
  int IORead(u8* buf) override;
  int IOWrite(u8 const* buf, size_t len) override;

private:
  uint8_t m_net_slot = 0;
  std::atomic<bool> m_connected{false};

  std::mutex m_rx_mutex;
  std::deque<Report> m_rx_queue;
  Common::Event m_rx_or_wakeup_event;
};

class WiimoteScannerNetwork final : public WiimoteScannerBackend
{
public:
  WiimoteScannerNetwork();
  ~WiimoteScannerNetwork() override;

  bool IsReady() const override;
  void FindWiimotes(std::vector<Wiimote*>& wiimotes, Wiimote*& board) override;
  void Update() override;
  void RequestStopSearching() override;
};

}  // namespace WiimoteReal
