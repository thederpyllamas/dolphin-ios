// Copyright 2022 DolphiniOS Project
// SPDX-License-Identifier: GPL-2.0-or-later

#import "ConfigGeneralViewController.h"

#import "Core/Config/MainSettings.h"

#import "LocalizationUtil.h"

@interface ConfigGeneralViewController ()

@end

@implementation ConfigGeneralViewController {
  DOLSwitch* _customFrameCapSwitch;
}

- (void)viewDidLoad {
  [super viewDidLoad];
  
  self.dualCoreSwitch.on = Config::Get(Config::MAIN_CPU_THREAD);
  [self.dualCoreSwitch addValueChangedTarget:self action:@selector(dualCoreChanged)];
  
  self.cheatsSwitch.on = Config::Get(Config::MAIN_ENABLE_CHEATS);
  [self.cheatsSwitch addValueChangedTarget:self action:@selector(cheatsChanged)];
  
  self.mismatchedRegionSwitch.on = Config::Get(Config::MAIN_OVERRIDE_REGION_SETTINGS);
  [self.mismatchedRegionSwitch addValueChangedTarget:self action:@selector(mismatchedRegionChanged)];
  
  self.changeDiscsSwitch.on = Config::Get(Config::MAIN_AUTO_DISC_CHANGE);
  [self.changeDiscsSwitch addValueChangedTarget:self action:@selector(changeDiscsChanged)];
}

- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  
  int speedLimit = Config::Get(Config::MAIN_EMULATION_SPEED) * 100;
  
  if (speedLimit == 0) {
    self.speedLimitLabel.text = DOLCoreLocalizedString(@"Unlimited");
  } else {
    self.speedLimitLabel.text = [NSString stringWithFormat:@"%d%%", speedLimit];
  }
  
  NSString* region;
  switch (Config::Get(Config::MAIN_FALLBACK_REGION)) {
    case DiscIO::Region::NTSC_J:
      region = @"NTSC-J";
      break;
    case DiscIO::Region::NTSC_U:
      region = @"NTSC-U";
      break;
    case DiscIO::Region::PAL:
      region = @"PAL";
      break;
    case DiscIO::Region::NTSC_K:
      region = @"NTSC-K";
      break;
    default:
      region = @"Error";
      break;
  }
  
  self.regionLabel.text = DOLCoreLocalizedString(region);

  if (_customFrameCapSwitch) {
    _customFrameCapSwitch.on = Config::Get(Config::MAIN_CUSTOM_FRAME_CAP_ENABLED);
  }
  [self.tableView reloadData];
}

- (void)customFrameCapChanged {
  Config::SetBaseOrCurrent(Config::MAIN_CUSTOM_FRAME_CAP_ENABLED, _customFrameCapSwitch.on);
  Config::Save();
}

- (NSString*)formattedTargetFps {
  const int fps = Config::Get(Config::MAIN_CUSTOM_FRAME_CAP_FPS);
  if (fps <= 0) {
    return DOLCoreLocalizedString(@"Unlimited");
  }
  return [NSString stringWithFormat:@"%d FPS", fps];
}

- (void)applyTargetFps:(int)fps {
  Config::SetBaseOrCurrent(Config::MAIN_CUSTOM_FRAME_CAP_FPS, fps);
  Config::Save();
  [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:2] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)presentCustomFpsInput {
  UIAlertController* alert = [UIAlertController alertControllerWithTitle:@"Custom Target FPS"
                                                                 message:@"Enter 0 for Unlimited, or 15–120 FPS."
                                                          preferredStyle:UIAlertControllerStyleAlert];
  [alert addTextFieldWithConfigurationHandler:^(UITextField* textField) {
    textField.keyboardType = UIKeyboardTypeNumberPad;
    textField.text = [NSString stringWithFormat:@"%d", Config::Get(Config::MAIN_CUSTOM_FRAME_CAP_FPS)];
  }];

  [alert addAction:[UIAlertAction actionWithTitle:DOLCoreLocalizedString(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
  [alert addAction:[UIAlertAction actionWithTitle:DOLCoreLocalizedString(@"OK") style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
    NSInteger value = [alert.textFields.firstObject.text integerValue];
    if (value <= 0) {
      value = 0;
    } else if (value < 15) {
      value = 15;
    } else if (value > 120) {
      value = 120;
    }
    [self applyTargetFps:(int)value];
  }]];

  [self presentViewController:alert animated:true completion:nil];
}

- (void)presentTargetFpsPickerFromIndexPath:(NSIndexPath*)indexPath {
  UIAlertController* sheet = [UIAlertController alertControllerWithTitle:@"Target FPS"
                                                                 message:nil
                                                          preferredStyle:UIAlertControllerStyleActionSheet];

  NSArray<NSNumber*>* presets = @[@0, @30, @40, @45, @50, @60, @90, @120];
  for (NSNumber* preset in presets) {
    const int fps = [preset intValue];
    NSString* title = fps == 0 ? DOLCoreLocalizedString(@"Unlimited") : [NSString stringWithFormat:@"%d FPS", fps];
    [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
      [self applyTargetFps:fps];
    }]];
  }

  [sheet addAction:[UIAlertAction actionWithTitle:@"Custom..." style:UIAlertActionStyleDefault handler:^(UIAlertAction*) {
    [self presentCustomFpsInput];
  }]];
  [sheet addAction:[UIAlertAction actionWithTitle:DOLCoreLocalizedString(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];

  if (sheet.popoverPresentationController) {
    UITableViewCell* cell = [self.tableView cellForRowAtIndexPath:indexPath];
    sheet.popoverPresentationController.sourceView = cell ?: self.view;
    sheet.popoverPresentationController.sourceRect = cell ? cell.bounds : self.view.bounds;
  }

  [self presentViewController:sheet animated:true completion:nil];
}

#pragma mark - Dynamic Custom Framecap Section

- (NSInteger)numberOfSectionsInTableView:(UITableView*)tableView {
  return [super numberOfSectionsInTableView:tableView] + 1;
}

- (NSInteger)tableView:(UITableView*)tableView numberOfRowsInSection:(NSInteger)section {
  if (section == 2) {
    return 2;
  }
  return [super tableView:tableView numberOfRowsInSection:section];
}

- (NSString*)tableView:(UITableView*)tableView titleForHeaderInSection:(NSInteger)section {
  if (section == 2) {
    return @"Custom Framecap";
  }
  return [super tableView:tableView titleForHeaderInSection:section];
}

- (NSString*)tableView:(UITableView*)tableView titleForFooterInSection:(NSInteger)section {
  if (section == 2) {
    return @"When enabled, overrides Speed Limit using the target FPS (or Unlimited at 0).";
  }
  return [super tableView:tableView titleForFooterInSection:section];
}

- (CGFloat)tableView:(UITableView*)tableView heightForRowAtIndexPath:(NSIndexPath*)indexPath {
  if (indexPath.section == 2) {
    return UITableViewAutomaticDimension;
  }
  return [super tableView:tableView heightForRowAtIndexPath:indexPath];
}

- (CGFloat)tableView:(UITableView*)tableView estimatedHeightForRowAtIndexPath:(NSIndexPath*)indexPath {
  if (indexPath.section == 2) {
    return 44.0;
  }
  return [super tableView:tableView estimatedHeightForRowAtIndexPath:indexPath];
}

- (NSInteger)tableView:(UITableView*)tableView indentationLevelForRowAtIndexPath:(NSIndexPath*)indexPath {
  if (indexPath.section == 2) {
    return 0;
  }
  return [super tableView:tableView indentationLevelForRowAtIndexPath:indexPath];
}

- (UITableViewCell*)tableView:(UITableView*)tableView cellForRowAtIndexPath:(NSIndexPath*)indexPath {
  if (indexPath.section != 2) {
    return [super tableView:tableView cellForRowAtIndexPath:indexPath];
  }

  if (indexPath.row == 0) {
    UITableViewCell* cell = [tableView dequeueReusableCellWithIdentifier:@"CustomFrameCapToggleCell"];
    if (!cell) {
      cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"CustomFrameCapToggleCell"];
      cell.selectionStyle = UITableViewCellSelectionStyleNone;
      _customFrameCapSwitch = [[DOLSwitch alloc] init];
      [_customFrameCapSwitch addValueChangedTarget:self action:@selector(customFrameCapChanged)];
      cell.accessoryView = _customFrameCapSwitch;
    }
    cell.textLabel.text = @"Custom Framecap";
    _customFrameCapSwitch.on = Config::Get(Config::MAIN_CUSTOM_FRAME_CAP_ENABLED);
    return cell;
  }

  UITableViewCell* cell = [tableView dequeueReusableCellWithIdentifier:@"CustomFrameCapFPSCell"];
  if (!cell) {
    cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"CustomFrameCapFPSCell"];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
  }
  cell.textLabel.text = @"Target FPS";
  cell.detailTextLabel.text = [self formattedTargetFps];
  return cell;
}

- (void)tableView:(UITableView*)tableView didSelectRowAtIndexPath:(NSIndexPath*)indexPath {
  if (indexPath.section == 2) {
    [tableView deselectRowAtIndexPath:indexPath animated:true];
    if (indexPath.row == 1) {
      [self presentTargetFpsPickerFromIndexPath:indexPath];
    }
    return;
  }
  [super tableView:tableView didSelectRowAtIndexPath:indexPath];
}

- (void)dualCoreChanged {
  Config::SetBaseOrCurrent(Config::MAIN_CPU_THREAD, self.dualCoreSwitch.on);
}

- (void)cheatsChanged {
  Config::SetBaseOrCurrent(Config::MAIN_ENABLE_CHEATS, self.cheatsSwitch.on);
}

- (void)mismatchedRegionChanged {
  Config::SetBaseOrCurrent(Config::MAIN_OVERRIDE_REGION_SETTINGS, self.mismatchedRegionSwitch.on);
}

- (void)changeDiscsChanged {
  Config::SetBase(Config::MAIN_AUTO_DISC_CHANGE, self.changeDiscsSwitch.on);
}

@end
