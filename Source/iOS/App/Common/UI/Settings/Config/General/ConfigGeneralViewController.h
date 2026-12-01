// Copyright 2022 DolphiniOS Project
// SPDX-License-Identifier: GPL-2.0-or-later

#import <UIKit/UIKit.h>

#import "DOLSwitch.h"

NS_ASSUME_NONNULL_BEGIN

@interface ConfigGeneralViewController : UITableViewController

@property (weak, nonatomic) IBOutlet DOLSwitch* dualCoreSwitch;
@property (weak, nonatomic) IBOutlet DOLSwitch* cheatsSwitch;
@property (weak, nonatomic) IBOutlet DOLSwitch* mismatchedRegionSwitch;
@property (weak, nonatomic) IBOutlet DOLSwitch* changeDiscsSwitch;
@property (weak, nonatomic) IBOutlet DOLSwitch* speedLimitSwitch;
@property (weak, nonatomic) IBOutlet UITableViewCell* speedLimitCell;
@property (weak, nonatomic) IBOutlet UILabel* speedLimitLabel;
@property (weak, nonatomic) IBOutlet UILabel* regionLabel;
@property (weak, nonatomic) IBOutlet DOLSwitch* customFrameCapSwitch;
@property (weak, nonatomic) IBOutlet UITableViewCell* targetFpsCell;
@property (weak, nonatomic) IBOutlet UILabel* targetFpsLabel;

@end

NS_ASSUME_NONNULL_END
