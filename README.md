# UniPO · iOS

用 SwiftUI 写的校园社区。首页可以看同学的日常、学校通知和圈内讨论，也可以一键查看课表。探索页提供闲置交换、兴趣圈、活动、成长指南和工具箱。

## 体验青岚大学

运行个人体验工程即可使用本机校园，无需注册。点左上角的校名切换身份。普通同学 zzy 可以浏览和投稿，佳佳负责表白墙审核，周骏可以处理社团活动报名。各角色的作品和收藏保存在这台设备上。

本仓库只提供 iOS 客户端与个人体验版的编译、验收代码。构建不连接线上学校，不需要真实账号、Apple 签名材料或服务器凭据。模拟器截图使用虚构校园数据。仓库不提供 TestFlight 分发。

校园内的人名、事件与发言均为虚构。照片用于情境展示，摄影作品版权归原摄影者。
在「我的 → 设置 → 关于 → 图片来源」可查看出处。完整清单在
[TrialPhotoCredits.swift](ios/PersonalCampus/Features/TrialPhotoCredits.swift)，
照片使用条件见 [Unsplash License](https://unsplash.com/license)。另有三幅同学头像取自芝加哥艺术博物馆标记为[公版的作品](https://api.artic.edu/docs/#images)。

## 查看云端原生截图

仓库所有者向 `main` 推送涉及 iOS 源码或验收脚本的变更后，默认只在专用 iPhone 模拟器运行应用和测试。打开 Actions 中成功的「UniPO iOS previews」运行，下载 `UniPO-iPhone-Preview-Evidence`，解压即可查看 PNG 原图。每张图片的校验值记录在同次作业的 `UniPO-Trial-PNG` 行。制品保留两天。

普通推送不会编译或上传真机包。提交说明以 `[motion] ` 开头时，单独录制交互并保留 `UniPO-iPhone-Motion`，不会生成截图集或 IPA。

只有明确需要真机安装包时，仓库所有者才在「Run workflow」选 `main` 分支，勾选 `build_ipa`，在 `confirm_main` 中输入小写 `main`。工作流先用 iPhoneOS 编译、验包并保存 `UniPO-iPhone-Unsigned`，再执行完整的模拟器测试。模拟器测试通过后才会保存截图。设备制品只证明编译与验包成功，完整验收还要查看同次作业的测试结果。未签名的 Debug 包需要自行签装。

## 本地准备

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
python3.12 -B scripts/ios_personal.py build result/UniPO-50004-unsigned.ipa &&
python3.12 -B scripts/ios_personal.py verify result/UniPO-50004-unsigned.ipa
~~~

各命令都要使用新的输出路径，校验命令除外。请使用上述脚本生成临时工程，直接打开原项目无法启用体验身份。
编译和校验无需 Apple 账号。未签名 IPA 仍需单独签装。此包不提供正式发布、推送或 TestFlight 分发。
