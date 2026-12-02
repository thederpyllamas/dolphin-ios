// Copyright 2026 WiimoteNetBridge Contributors
// SPDX-License-Identifier: GPL-2.0-or-later

#import "WiimoteNetSettingsViewController.h"

#import <array>
#import <string>
#import <vector>

#import "Common/Config/Config.h"
#import "Core/Config/MainSettings.h"
#import "Core/HW/Wiimote.h"
#import "Core/HW/WiimoteReal/IONetwork.h"
#import "Core/HW/WiimoteReal/WiimoteReal.h"
#import "FoundationStringUtil.h"

namespace
{
struct DiscoveredHost
{
  std::string ip;
  std::string name;
  uint16_t tcp_port = WiimoteNet::DEFAULT_TCP_PORT;
  uint8_t slot_mask = 0;
};

class WiimoteNetSettingsObserver;
}  // namespace

@interface WiimoteNetSettingsViewController () <UITextFieldDelegate>
- (void)handleDiscoveryHost:(NSString*)ip
                       name:(NSString*)name
                    tcpPort:(uint16_t)port
                   slotMask:(uint8_t)mask;
- (void)handleConnectionState:(BOOL)connected hostIp:(NSString*)ip;
- (void)handleSlotStatus:(uint8_t)slot status:(const WiimoteNet::SlotStatusPayload&)status;
@end

namespace
{
class WiimoteNetSettingsObserver final : public WiimoteReal::IWiimoteNetObserver
{
public:
  explicit WiimoteNetSettingsObserver(WiimoteNetSettingsViewController* vc) : m_vc(vc) {}

  void OnDiscoveryHostFound(const std::string& host_ip,
                            const WiimoteNet::DiscoveryBeacon& beacon) override
  {
    NSString* ip = CppToFoundationString(host_ip);
    NSString* name = CppToFoundationString(std::string(beacon.host_name));
    const uint16_t port = beacon.tcp_control_port;
    const uint8_t mask = beacon.connected_slot_mask;
    __weak WiimoteNetSettingsViewController* weak_vc = m_vc;
    dispatch_async(dispatch_get_main_queue(), ^{
      [weak_vc handleDiscoveryHost:ip name:name tcpPort:port slotMask:mask];
    });
  }

  void OnConnectionStateChanged(bool connected, const std::string& host_ip) override
  {
    NSString* ip = CppToFoundationString(host_ip);
    __weak WiimoteNetSettingsViewController* weak_vc = m_vc;
    dispatch_async(dispatch_get_main_queue(), ^{
      [weak_vc handleConnectionState:(connected ? YES : NO) hostIp:ip];
    });
  }

  void OnSlotStatusUpdated(uint8_t slot, const WiimoteNet::SlotStatusPayload& status) override
  {
    const auto copy = status;
    __weak WiimoteNetSettingsViewController* weak_vc = m_vc;
    dispatch_async(dispatch_get_main_queue(), ^{
      [weak_vc handleSlotStatus:slot status:copy];
    });
  }

private:
  __weak WiimoteNetSettingsViewController* m_vc;
};
}  // namespace

@implementation WiimoteNetSettingsViewController
{
  std::unique_ptr<WiimoteNetSettingsObserver> _observer;
  std::vector<DiscoveredHost> _discoveredHosts;
  BOOL _isConnected;
  NSString* _connectedIp;
  std::array<WiimoteNet::SlotStatusPayload, WiimoteNet::MAX_SLOTS> _slotStatuses;

  UISwitch* _enableSwitch;
  UISwitch* _autoDiscoverSwitch;
  UISwitch* _speakerSwitch;
  UITextField* _hostField;
  UITextField* _portField;
}

- (instancetype)init
{
  return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad
{
  [super viewDidLoad];
  self.title = @"WiimoteNet Bridge";

  _enableSwitch = [[UISwitch alloc] init];
  _enableSwitch.on = Config::Get(Config::MAIN_WIIMOTE_NET_ENABLED);
  [_enableSwitch addTarget:self
                    action:@selector(onEnableChanged:)
          forControlEvents:UIControlEventValueChanged];

  _autoDiscoverSwitch = [[UISwitch alloc] init];
  _autoDiscoverSwitch.on = Config::Get(Config::MAIN_WIIMOTE_NET_AUTO_DISCOVER);
  [_autoDiscoverSwitch addTarget:self
                          action:@selector(onAutoDiscoverChanged:)
                forControlEvents:UIControlEventValueChanged];

  _speakerSwitch = [[UISwitch alloc] init];
  _speakerSwitch.on = Config::Get(Config::MAIN_WIIMOTE_ENABLE_SPEAKER);
  [_speakerSwitch addTarget:self
                     action:@selector(onSpeakerChanged:)
           forControlEvents:UIControlEventValueChanged];

  _hostField = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 180, 30)];
  _hostField.textAlignment = NSTextAlignmentRight;
  _hostField.placeholder = @"Auto (LAN IP)";
  _hostField.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
  _hostField.returnKeyType = UIReturnKeyDone;
  _hostField.delegate = self;
  _hostField.text = CppToFoundationString(Config::Get(Config::MAIN_WIIMOTE_NET_HOST));

  _portField = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 100, 30)];
  _portField.textAlignment = NSTextAlignmentRight;
  _portField.keyboardType = UIKeyboardTypeNumberPad;
  _portField.returnKeyType = UIReturnKeyDone;
  _portField.delegate = self;
  _portField.text = [NSString stringWithFormat:@"%d", Config::Get(Config::MAIN_WIIMOTE_NET_PORT)];

  _observer = std::make_unique<WiimoteNetSettingsObserver>(self);
  WiimoteReal::RegisterWiimoteNetObserver(_observer.get());
}

- (void)dealloc
{
  if (_observer)
    WiimoteReal::UnregisterWiimoteNetObserver(_observer.get());
}

- (void)onEnableChanged:(UISwitch*)sender
{
  const bool enabled = sender.on;
  Config::SetBaseOrCurrent(Config::MAIN_WIIMOTE_NET_ENABLED, enabled);
  Config::SetBaseOrCurrent(Config::MAIN_CONNECT_WIIMOTES_FOR_CONTROLLER_INTERFACE, enabled);
  Config::SetBaseOrCurrent(Config::MAIN_WIIMOTE_CONTINUOUS_SCANNING, enabled);
  WiimoteReal::Initialize(::Wiimote::InitializeMode::DO_NOT_WAIT_FOR_WIIMOTES);
  if (enabled)
    WiimoteReal::Refresh();
  [self.tableView reloadData];
}

- (void)onAutoDiscoverChanged:(UISwitch*)sender
{
  Config::SetBaseOrCurrent(Config::MAIN_WIIMOTE_NET_AUTO_DISCOVER, (bool)sender.on);
}

- (void)onSpeakerChanged:(UISwitch*)sender
{
  Config::SetBaseOrCurrent(Config::MAIN_WIIMOTE_ENABLE_SPEAKER, (bool)sender.on);
}

- (void)saveHostAndPort
{
  Config::SetBaseOrCurrent(Config::MAIN_WIIMOTE_NET_HOST, FoundationToCppString(_hostField.text ?: @""));
  const int port = [_portField.text intValue];
  if (port >= 1024 && port <= 65535)
    Config::SetBaseOrCurrent(Config::MAIN_WIIMOTE_NET_PORT, port);
  WiimoteReal::Refresh();
}

- (BOOL)textFieldShouldReturn:(UITextField*)textField
{
  [textField resignFirstResponder];
  [self saveHostAndPort];
  return YES;
}

- (void)textFieldDidEndEditing:(UITextField*)textField
{
  [self saveHostAndPort];
}

- (void)handleDiscoveryHost:(NSString*)ip
                       name:(NSString*)name
                    tcpPort:(uint16_t)port
                   slotMask:(uint8_t)mask
{
  const std::string ip_cpp = FoundationToCppString(ip);
  const std::string name_cpp = FoundationToCppString(name);
  bool updated = false;
  for (auto& h : _discoveredHosts)
  {
    if (h.ip == ip_cpp)
    {
      h.name = name_cpp;
      h.tcp_port = port;
      h.slot_mask = mask;
      updated = true;
      break;
    }
  }
  if (!updated)
    _discoveredHosts.push_back(DiscoveredHost{ip_cpp, name_cpp, port, mask});
  [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:1]
                withRowAnimation:UITableViewRowAnimationNone];
}

- (void)handleConnectionState:(BOOL)connected hostIp:(NSString*)ip
{
  _isConnected = connected;
  _connectedIp = ip;
  [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:2]
                withRowAnimation:UITableViewRowAnimationNone];
}

- (void)handleSlotStatus:(uint8_t)slot status:(const WiimoteNet::SlotStatusPayload&)status
{
  if (slot < WiimoteNet::MAX_SLOTS)
    _slotStatuses[slot] = status;
  [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:2]
                withRowAnimation:UITableViewRowAnimationNone];
}

#pragma mark - UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView*)tableView
{
  return 3;
}

- (NSString*)tableView:(UITableView*)tableView titleForHeaderInSection:(NSInteger)section
{
  switch (section)
  {
  case 0:
    return @"Connection Settings";
  case 1:
    return @"Discovered Bridges (LAN)";
  case 2:
    return @"Bridge Status & Wii Remotes";
  default:
    return nil;
  }
}

- (NSString*)tableView:(UITableView*)tableView titleForFooterInSection:(NSInteger)section
{
  if (section == 0)
  {
    return @"Enable WiimoteNet and select the 'Wii Remote with MotionPlus Pointing' profile under "
           @"an Emulated Wii Remote port for full MotionPlus pointer support.";
  }
  return nil;
}

- (NSInteger)tableView:(UITableView*)tableView numberOfRowsInSection:(NSInteger)section
{
  switch (section)
  {
  case 0:
    return 5;
  case 1:
    return _discoveredHosts.empty() ? 1 : static_cast<NSInteger>(_discoveredHosts.size());
  case 2:
    return 5;  // 1 connection status row + 4 Wii Remote slot rows
  default:
    return 0;
  }
}

- (UITableViewCell*)tableView:(UITableView*)tableView
        cellForRowAtIndexPath:(NSIndexPath*)indexPath
{
  UITableViewCell* cell =
      [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];

  if (indexPath.section == 0)
  {
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    switch (indexPath.row)
    {
    case 0:
      cell.textLabel.text = @"Enable WiimoteNet";
      cell.accessoryView = _enableSwitch;
      break;
    case 1:
      cell.textLabel.text = @"Auto-Discover on LAN";
      cell.accessoryView = _autoDiscoverSwitch;
      break;
    case 2:
      cell.textLabel.text = @"Host IP";
      cell.accessoryView = _hostField;
      break;
    case 3:
      cell.textLabel.text = @"TCP Port";
      cell.accessoryView = _portField;
      break;
    case 4:
      cell.textLabel.text = @"Speaker Audio (Opt-In)";
      cell.accessoryView = _speakerSwitch;
      break;
    }
  }
  else if (indexPath.section == 1)
  {
    if (_discoveredHosts.empty())
    {
      cell.textLabel.text = @"Scanning for bridges...";
      cell.textLabel.textColor = [UIColor secondaryLabelColor];
      cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    else
    {
      const auto& h = _discoveredHosts[static_cast<size_t>(indexPath.row)];
      const std::string& label = h.name.empty() ? h.ip : h.name;
      cell.textLabel.text = CppToFoundationString(label);
      int count = 0;
      for (int i = 0; i < 4; ++i)
        if (h.slot_mask & (1u << i))
          ++count;
      cell.detailTextLabel.text =
          [NSString stringWithFormat:@"%@:%u (%d remotes)", CppToFoundationString(h.ip), h.tcp_port, count];
    }
  }
  else if (indexPath.section == 2)
  {
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (indexPath.row == 0)
    {
      cell.textLabel.text = @"Bridge Connection";
      cell.detailTextLabel.text = _isConnected ?
                                      [NSString stringWithFormat:@"Connected (%@)", _connectedIp ?: @""] :
                                      @"Disconnected";
    }
    else
    {
      const int slot = static_cast<int>(indexPath.row - 1);
      const auto& st = _slotStatuses[slot];
      cell.textLabel.text = [NSString stringWithFormat:@"Wii Remote %d", slot + 1];
      if (!st.connected)
      {
        cell.detailTextLabel.text = @"Not Connected";
      }
      else
      {
        NSString* mp = st.motionplus_available ? @"MotionPlus" : @"Standard";
        NSString* bat = st.battery_pct <= 100 ?
                            [NSString stringWithFormat:@"%u%%", st.battery_pct] :
                            @"--%";
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ | %@", mp, bat];
      }
    }
  }

  return cell;
}

- (void)tableView:(UITableView*)tableView didSelectRowAtIndexPath:(NSIndexPath*)indexPath
{
  [tableView deselectRowAtIndexPath:indexPath animated:YES];
  if (indexPath.section == 1 && !_discoveredHosts.empty())
  {
    const auto& h = _discoveredHosts[static_cast<size_t>(indexPath.row)];
    _hostField.text = CppToFoundationString(h.ip);
    _portField.text = [NSString stringWithFormat:@"%u", h.tcp_port];
    [self saveHostAndPort];
  }
}

@end
