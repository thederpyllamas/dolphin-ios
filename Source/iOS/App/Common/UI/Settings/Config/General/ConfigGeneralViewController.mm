// Copyright 2022 DolphiniOS Project
// SPDX-License-Identifier: GPL-2.0-or-later

#import "ConfigGeneralViewController.h"

#import "Core/Config/MainSettings.h"

#import "LocalizationUtil.h"

@interface ConfigGeneralViewController ()

@end

@implementation ConfigGeneralViewController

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

  self.speedLimitSwitch.on = Config::Get(Config::MAIN_SPEED_LIMIT_ENABLED);
  [self.speedLimitSwitch addValueChangedTarget:self action:@selector(speedLimitSwitchChanged)];

  self.customFrameCapSwitch.on = Config::Get(Config::MAIN_CUSTOM_FRAME_CAP_ENABLED);
  [self.customFrameCapSwitch addValueChangedTarget:self action:@selector(customFrameCapChanged)];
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
  self.targetFpsLabel.text = [self formattedTargetFps];
  [self updateFrameRateControlStates];
}

- (void)updateFrameRateControlStates {
  bool speedLimitEnabled = Config::Get(Config::MAIN_SPEED_LIMIT_ENABLED);
  const bool customFrameCapEnabled = Config::Get(Config::MAIN_CUSTOM_FRAME_CAP_ENABLED);

  if (speedLimitEnabled && customFrameCapEnabled) {
    speedLimitEnabled = false;
    Config::SetBaseOrCurrent(Config::MAIN_SPEED_LIMIT_ENABLED, false);
  }

  self.speedLimitSwitch.on = speedLimitEnabled;
  self.customFrameCapSwitch.on = customFrameCapEnabled;

  // Mutual exclusion: enabling one greys out and disables the other.
  self.speedLimitSwitch.enabled = !customFrameCapEnabled;
  self.speedLimitSwitch.superview.alpha = customFrameCapEnabled ? 0.4f : 1.0f;

  const bool speedRowEnabled = speedLimitEnabled && !customFrameCapEnabled;
  self.speedLimitCell.userInteractionEnabled = speedRowEnabled;
  self.speedLimitCell.contentView.alpha = speedRowEnabled ? 1.0f : 0.4f;

  self.customFrameCapSwitch.enabled = !speedLimitEnabled;
  self.customFrameCapSwitch.superview.alpha = speedLimitEnabled ? 0.4f : 1.0f;

  const bool fpsRowEnabled = customFrameCapEnabled && !speedLimitEnabled;
  self.targetFpsCell.userInteractionEnabled = fpsRowEnabled;
  self.targetFpsCell.contentView.alpha = fpsRowEnabled ? 1.0f : 0.4f;
}

- (void)speedLimitSwitchChanged {
  const bool enabled = self.speedLimitSwitch.on;
  Config::SetBaseOrCurrent(Config::MAIN_SPEED_LIMIT_ENABLED, enabled);
  if (enabled && Config::Get(Config::MAIN_CUSTOM_FRAME_CAP_ENABLED)) {
    Config::SetBaseOrCurrent(Config::MAIN_CUSTOM_FRAME_CAP_ENABLED, false);
  }
  Config::Save();
  [self updateFrameRateControlStates];
}

- (void)customFrameCapChanged {
  const bool enabled = self.customFrameCapSwitch.on;
  Config::SetBaseOrCurrent(Config::MAIN_CUSTOM_FRAME_CAP_ENABLED, enabled);
  if (enabled && Config::Get(Config::MAIN_SPEED_LIMIT_ENABLED)) {
    Config::SetBaseOrCurrent(Config::MAIN_SPEED_LIMIT_ENABLED, false);
  }
  Config::Save();
  [self updateFrameRateControlStates];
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
  self.targetFpsLabel.text = [self formattedTargetFps];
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

- (void)tableView:(UITableView*)tableView didSelectRowAtIndexPath:(NSIndexPath*)indexPath {
  if (indexPath.section == 2 && indexPath.row == 1) {
    [tableView deselectRowAtIndexPath:indexPath animated:true];
    [self presentTargetFpsPickerFromIndexPath:indexPath];
  }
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
