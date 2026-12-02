// Copyright 2026 WiimoteNetBridge Contributors
// SPDX-License-Identifier: GPL-2.0-or-later

#import "WiimoteNetSettingsViewController.h"

#import <array>
#import <string>

#import "Common/Config/Config.h"
#import "Core/Config/MainSettings.h"
#import "Core/HW/Wiimote.h"
#import "Core/HW/WiimoteReal/IONetwork.h"
#import "Core/HW/WiimoteReal/WiimoteReal.h"
#import "FoundationStringUtil.h"

namespace
{
class WiimoteNetSettingsObserver;
}  // namespace

@interface WiimoteNetSettingsViewController () <UITextFieldDelegate>
- (void)handleConnectionState:(BOOL)connected hostIp:(NSString*)ip statusMsg:(NSString*)msg;
- (void)handleSlotStatus:(uint8_t)slot status:(const WiimoteNet::SlotStatusPayload&)status;
@end

namespace
{
class WiimoteNetSettingsObserver final : public WiimoteReal::IWiimoteNetObserver
{
public:
  explicit WiimoteNetSettingsObserver(WiimoteNetSettingsViewController* vc) : m_vc(vc) {}

  void OnDiscoveryHostFound(const std::string& /*host_ip*/,
                            const ::WiimoteNet::DiscoveryBeacon& /*beacon*/) override
  {
  }

  void OnConnectionStateChanged(bool connected, const std::string& host_ip,
                                const std::string& status_msg) override
  {
    NSString* ip = CppToFoundationString(host_ip);
    NSString* msg = CppToFoundationString(status_msg);
    __weak WiimoteNetSettingsViewController* weak_vc = m_vc;
    dispatch_async(dispatch_get_main_queue(), ^{
      [weak_vc handleConnectionState:(connected ? YES : NO) hostIp:ip statusMsg:msg];
    });
  }

  void OnSlotStatusUpdated(uint8_t slot, const ::WiimoteNet::SlotStatusPayload& status) override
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
  BOOL _isConnected;
  NSString* _connectedIp;
  NSString* _statusMsg;
  std::array<WiimoteNet::SlotStatusPayload, WiimoteNet::MAX_SLOTS> _slotStatuses;

  UISwitch* _enableSwitch;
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

  _speakerSwitch = [[UISwitch alloc] init];
  _speakerSwitch.on = Config::Get(Config::MAIN_WIIMOTE_ENABLE_SPEAKER);
  [_speakerSwitch addTarget:self
                     action:@selector(onSpeakerChanged:)
           forControlEvents:UIControlEventValueChanged];

  _hostField = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 180, 30)];
  _hostField.textAlignment = NSTextAlignmentRight;
  _hostField.placeholder = @"192.168.1.x";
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
  WiimoteReal::Initialize(::Wiimote::InitializeMode::DO_NOT_WAIT_FOR_WIIMOTES);
  WiimoteReal::Refresh();
}

- (void)dealloc
{
  if (_observer)
    WiimoteReal::UnregisterWiimoteNetObserver(_observer.get());
}

- (void)onEnableChanged:(UISwitch*)sender
{
  [self saveHostAndPort];
  const bool enabled = sender.on;
  Config::SetBaseOrCurrent(Config::MAIN_WIIMOTE_NET_ENABLED, enabled);
  Config::SetBaseOrCurrent(Config::MAIN_CONNECT_WIIMOTES_FOR_CONTROLLER_INTERFACE, enabled);
  Config::SetBaseOrCurrent(Config::MAIN_WIIMOTE_CONTINUOUS_SCANNING, enabled);
  WiimoteReal::Initialize(::Wiimote::InitializeMode::DO_NOT_WAIT_FOR_WIIMOTES);
  if (enabled)
    WiimoteReal::Refresh();
  [self.tableView reloadData];
}

- (void)onSpeakerChanged:(UISwitch*)sender
{
  Config::SetBaseOrCurrent(Config::MAIN_WIIMOTE_ENABLE_SPEAKER, (bool)sender.on);
}

- (void)saveHostAndPort
{
  Config::SetBaseOrCurrent(Config::MAIN_WIIMOTE_NET_HOST,
                           FoundationToCppString(_hostField.text ?: @""));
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

- (void)handleConnectionState:(BOOL)connected hostIp:(NSString*)ip statusMsg:(NSString*)msg
{
  _isConnected = connected;
  _connectedIp = ip;
  _statusMsg = msg;
  [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:1]
                withRowAnimation:UITableViewRowAnimationNone];
}

- (void)handleSlotStatus:(uint8_t)slot status:(const WiimoteNet::SlotStatusPayload&)status
{
  if (slot < WiimoteNet::MAX_SLOTS)
    _slotStatuses[slot] = status;
  [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:1]
                withRowAnimation:UITableViewRowAnimationNone];
}

#pragma mark - UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView*)tableView
{
  return 2;
}

- (NSString*)tableView:(UITableView*)tableView titleForHeaderInSection:(NSInteger)section
{
  switch (section)
  {
  case 0:
    return @"Connection Settings";
  case 1:
    return @"Bridge Status & Wii Remotes";
  default:
    return nil;
  }
}

- (NSString*)tableView:(UITableView*)tableView titleForFooterInSection:(NSInteger)section
{
  if (section == 0)
  {
    return @"Enter the Host IP shown in WiimoteNetBridge, enable WiimoteNet, and select the "
           @"'Wii Remote with MotionPlus Pointing' profile under an Emulated Wii Remote port.";
  }
  return nil;
}

- (NSInteger)tableView:(UITableView*)tableView numberOfRowsInSection:(NSInteger)section
{
  switch (section)
  {
  case 0:
    return 4;
  case 1:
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
  cell.selectionStyle = UITableViewCellSelectionStyleNone;

  if (indexPath.section == 0)
  {
    switch (indexPath.row)
    {
    case 0:
      cell.textLabel.text = @"Enable WiimoteNet";
      cell.accessoryView = _enableSwitch;
      break;
    case 1:
      cell.textLabel.text = @"Host IP";
      cell.accessoryView = _hostField;
      break;
    case 2:
      cell.textLabel.text = @"TCP Port";
      cell.accessoryView = _portField;
      break;
    case 3:
      cell.textLabel.text = @"Speaker Audio (Opt-In)";
      cell.accessoryView = _speakerSwitch;
      break;
    }
  }
  else if (indexPath.section == 1)
  {
    if (indexPath.row == 0)
    {
      cell.textLabel.text = @"Bridge Connection";
      if (_isConnected)
      {
        cell.detailTextLabel.text =
            [NSString stringWithFormat:@"Connected (%@)", _connectedIp ?: @""];
      }
      else
      {
        cell.detailTextLabel.text = _statusMsg.length > 0 ? _statusMsg : @"Disconnected";
      }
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

@end
