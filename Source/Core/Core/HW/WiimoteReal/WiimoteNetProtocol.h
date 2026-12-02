// Copyright 2026 WiimoteNetBridge Contributors
// SPDX-License-Identifier: GPL-2.0-or-later

#pragma once

#include <array>
#include <cstdint>
#include <cstring>

namespace WiimoteNet
{
inline constexpr uint32_t PROTOCOL_MAGIC = 0x544E4D57u;  // 'WMNT' (little-endian)
inline constexpr uint16_t PROTOCOL_VERSION = 1;

inline constexpr uint16_t DEFAULT_TCP_PORT = 5555;
inline constexpr uint16_t DEFAULT_UDP_PORT = 5556;
inline constexpr uint16_t DEFAULT_DISCOVERY_PORT = 5555;

inline constexpr uint8_t MAX_SLOTS = 4;
inline constexpr uint8_t SLOT_SESSION = 0xFF;
inline constexpr uint8_t MAX_HID_PAYLOAD = 23;

inline constexpr uint32_t HEARTBEAT_INTERVAL_MS = 1000;
inline constexpr uint32_t HEARTBEAT_TIMEOUT_MS = 3000;

enum DiscoveryFlags : uint16_t
{
  DISCOVERY_FLAG_CLIENT_CONNECTED = 1u << 0,
  DISCOVERY_FLAG_MOTIONPLUS_PASSTHROUGH = 1u << 1,
  DISCOVERY_FLAG_SPEAKER_SUPPORTED = 1u << 2,
};

enum HostCaps : uint32_t
{
  HOST_CAP_MOTIONPLUS_PASSTHROUGH = 1u << 0,
  HOST_CAP_RAW_HID_23B = 1u << 1,
  HOST_CAP_SPEAKER_OPT_IN = 1u << 2,
};

enum ClientCaps : uint32_t
{
  CLIENT_CAP_RAW_HID_23B = 1u << 0,
  CLIENT_CAP_SPEAKER_AUDIO = 1u << 1,
};

enum class MsgType : uint8_t
{
  Hello = 0x01,
  HelloAck = 0x02,
  Ping = 0x03,
  Pong = 0x04,

  SlotStatus = 0x10,
  ClaimSlot = 0x11,
  ReleaseSlot = 0x12,

  HidCtrlOut = 0x20,  // Client -> Host (TCP: 0x12..0x17, 0x19, 0x1A)
  HidCtrlIn = 0x21,   // Host -> Client (TCP: 0x20, 0x21, 0x22)

  HidRtIn = 0x30,     // Host -> Client (UDP: 0x30..0x3F)
  HidRtOut = 0x31,    // Client -> Host (UDP: 0x10, 0x11, 0x18)
};

enum class RemoteModel : uint8_t
{
  Unknown = 0,
  RVL_CNT_01 = 1,     // Standard Wii Remote (no built-in MotionPlus)
  RVL_CNT_01_TR = 2,  // Wii Remote Plus (built-in MotionPlus)
  RVL_WBC_01 = 3,     // Wii Balance Board
};

enum class ExtensionType : uint8_t
{
  None = 0,
  Nunchuk = 1,
  Classic = 2,
  MotionPlus = 3,
  Unknown = 0xFF,
};

enum class OwnershipState : uint8_t
{
  LocalPreview = 0,       // State A: Bridge owns HID writes for local GUI preview
  ClientPassthrough = 1,  // State B: Network client owns HID writes; GUI passively sniffs
};

#pragma pack(push, 1)

struct DiscoveryBeacon
{
  uint32_t magic = PROTOCOL_MAGIC;
  uint16_t protocol_version = PROTOCOL_VERSION;
  uint16_t flags = 0;
  uint16_t tcp_control_port = DEFAULT_TCP_PORT;
  uint16_t udp_data_port = DEFAULT_UDP_PORT;
  uint8_t connected_slot_mask = 0;
  uint8_t max_slots = MAX_SLOTS;
  uint8_t reserved[2] = {};
  char host_name[48] = {};
};
static_assert(sizeof(DiscoveryBeacon) == 64);

struct PacketHeader
{
  uint32_t magic = PROTOCOL_MAGIC;
  uint16_t version = PROTOCOL_VERSION;
  uint8_t type = 0;
  uint8_t slot = SLOT_SESSION;
  uint16_t payload_len = 0;
  uint16_t reserved = 0;
};
static_assert(sizeof(PacketHeader) == 12);

struct HelloPayload
{
  uint16_t protocol_version = PROTOCOL_VERSION;
  uint16_t reserved = 0;
  uint32_t client_caps = CLIENT_CAP_RAW_HID_23B;
  char client_name[32] = {};
};
static_assert(sizeof(HelloPayload) == 40);

struct HelloAckPayload
{
  uint8_t accepted = 1;
  uint8_t reserved = 0;
  uint16_t protocol_version = PROTOCOL_VERSION;
  uint32_t session_id = 0;
  uint32_t host_caps = 0;
  uint8_t connected_slot_mask = 0;
  uint8_t max_slots = MAX_SLOTS;
  uint8_t pad[2] = {};
};
static_assert(sizeof(HelloAckPayload) == 16);

struct PingPongPayload
{
  uint64_t timestamp_us = 0;
};
static_assert(sizeof(PingPongPayload) == 8);

struct SlotStatusPayload
{
  uint8_t connected = 0;
  uint8_t model = static_cast<uint8_t>(RemoteModel::Unknown);
  uint8_t motionplus_available = 0;
  uint8_t battery_pct = 0xFF;  // 0..100, 0xFF = unknown
  uint8_t active_extension = static_cast<uint8_t>(ExtensionType::None);
  uint8_t ownership_state = static_cast<uint8_t>(OwnershipState::LocalPreview);
  uint8_t device_id[6] = {};
};
static_assert(sizeof(SlotStatusPayload) == 12);

struct ClaimSlotPayload
{
  uint8_t slot = 0;
  uint8_t reserved[3] = {};
};
static_assert(sizeof(ClaimSlotPayload) == 4);

struct HidCtrlPayload
{
  uint8_t report_len = 0;
  uint8_t report[MAX_HID_PAYLOAD] = {};
};
static_assert(sizeof(HidCtrlPayload) == 24);

struct UdpRtInPacket
{
  PacketHeader header;  // type = HidRtIn, slot = 0..3, payload_len = 40
  uint32_t session_id = 0;
  uint32_t seq = 0;
  uint64_t host_ts_us = 0;
  uint8_t report_len = 0;
  uint8_t report[MAX_HID_PAYLOAD] = {};
};
static_assert(sizeof(UdpRtInPacket) == 52);

struct UdpRtOutPacket
{
  PacketHeader header;  // type = HidRtOut, slot = 0..3, payload_len = 32
  uint32_t session_id = 0;
  uint32_t seq = 0;
  uint8_t report_len = 0;
  uint8_t report[MAX_HID_PAYLOAD] = {};
};
static_assert(sizeof(UdpRtOutPacket) == 44);

#pragma pack(pop)

// Wrap-safe sequence comparison: returns true if `seq` is strictly newer than `last_seq`.
inline bool IsSeqNewer(uint32_t seq, uint32_t last_seq)
{
  return static_cast<int32_t>(seq - last_seq) > 0;
}

inline bool IsRealtimeInputReport(uint8_t report_id)
{
  return report_id >= 0x30 && report_id <= 0x3F;
}

inline bool IsRealtimeOutputReport(uint8_t report_id)
{
  return report_id == 0x10 || report_id == 0x11 || report_id == 0x18;
}

}  // namespace WiimoteNet
