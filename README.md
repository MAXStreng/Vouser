# Vouser

Vouser 是一款使用 Apple 原生 Liquid Glass 的旅行行程 App。iPhone 的最低系统版本为 iOS 26。项目使用 SwiftUI、User Notifications 和系统照片选择器，行程、订单、清单和票券保存在设备上。

## 在 Mac 上运行

用 Xcode 26 或更新版本打开 `Vouser.xcodeproj`，选择 `Vouser` scheme 和 iOS 26 或更新版本的 iPhone 模拟器，按 **Run**。连接 iPhone 时，在 **Signing & Capabilities** 选择你的开发团队。

首次启动带有一趟东京示例旅行。示例提醒只用于展示。点首页右上的加号创建自己的旅行，保存第一条提醒时，系统会请求通知权限。

## 验收

- 建立三天旅行，添加含具体时间的活动和待安排活动。长按事项或打开详情菜单可调整顺序。
- 为同一活动保存一条固定提醒和一条提前提醒。编辑活动时间，确认提前提醒跟随变化。删除活动后，确认旧通知取消。关闭系统通知权限后仍可保存行程。
- 建立跨时区、当地日期跨日的航班，检查出发和到达各自的当地时间。
- 从照片导入票券并保存，退出 App 后开启飞行模式，重新打开行程检查订单号和票券。地图导航交由 Apple 地图。
- 在清单中添加模板、勾选项目、编辑自定义项目，重启 App 后确认状态保留。

运行模型检查：

```sh
xcrun swiftc Vouser/Models.swift Vouser/SampleTrip.swift Tests/ModelChecks.swift -o /tmp/vouser-model-checks
/tmp/vouser-model-checks
```

