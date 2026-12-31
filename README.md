# UniPO · iOS

用 SwiftUI 写的校园社区。首页可以看同学的日常、学校通知和圈内讨论，也可以一键查看课表。探索页提供闲置交换、兴趣圈、活动、成长指南和工具箱。

## 体验青岚大学

运行个人体验工程即可使用本机校园，无需注册。点左上角的校名切换身份。林屿可以浏览和投稿，南风负责表白墙审核，阿遥可以处理活动报名。各角色的作品和收藏保存在这台设备上。

本仓库只提供 iOS 客户端与个人体验版的编译、验收代码。构建不连接线上学校，不需要真实账号、Apple 签名材料或服务器凭据。模拟器截图使用虚构校园数据。iPhoneOS 产物为未签名的 Debug 包，使用前需自行完成设备签名。仓库不提供 TestFlight 分发。

校园内的人名、事件与发言均为虚构。照片用于情境展示，摄影作品版权归原摄影者。
在「我的 → 设置 → 关于 → 图片来源」可查看出处。完整清单在
[TrialPhotoCredits.swift](ios/PersonalCampus/Features/TrialPhotoCredits.swift)，
使用条件见 [Unsplash License](https://unsplash.com/license)。

准备 Xcode 26、iOS 26 的 iPhone 模拟器、XcodeGen 和 Python 3.12。在仓库根目录运行以下命令。

~~~bash
shasum -a 256 -c SHA256SUMS.txt
~~~

## 在模拟器中自己操作

校验全部通过后，运行下面的命令。在 Xcode 选择 UniPO 和 iPhone 模拟器，按 ⌘R 运行。

~~~bash
(
set -e
python3.12 -B - <<'PY'
from pathlib import Path
import sys
sys.path.insert(0, "scripts")
from ios_personal import stage
work = Path("result/interactive")
work.mkdir(parents=True)
stage(Path("ios"), work / "ios")
PY
cd result/interactive/ios
xcodegen generate
open UniPO.xcodeproj
)
~~~

## 自动采集界面和操作录像

首次安装图像校验依赖需要访问 Python 软件包源，也可以使用含指定版本的本地安装包。

~~~bash
python3.12 -m venv .venv &&
.venv/bin/python -m pip install --only-binary=:all: --require-hashes -r scripts/ios-screens-requirements.txt &&
.venv/bin/python -B scripts/ios_trial_evidence.py result/screens &&
open result/screens
~~~

测试创建本次专用模拟器，完成后将其清理。需要操作录像时，另行运行下列命令。

~~~bash
.venv/bin/python -B scripts/ios_motion.py result/motion
~~~

## 可选的真机编译

这一步直接使用 Python 3.12，无需预先采集界面。

~~~bash
python3.12 -B scripts/ios_personal.py build result/UniPO-50002-unsigned.ipa &&
python3.12 -B scripts/ios_personal.py verify result/UniPO-50002-unsigned.ipa
~~~

各命令都要使用新的输出路径，校验命令除外。请使用上述脚本生成临时工程，直接打开原项目无法启用体验身份。
编译和校验无需 Apple 账号。未签名 IPA 仍需单独签装。此包不提供正式发布、推送或 TestFlight 分发。
