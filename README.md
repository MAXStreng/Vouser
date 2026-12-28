# Vouser

Vouser 是一款使用 Apple 原生 Liquid Glass 的旅行行程 App。iPhone 的最低系统版本为 iOS 26。项目使用 SwiftUI、User Notifications 和系统照片选择器，行程、订单、清单和票券保存在设备上。

## 在 Mac 上运行

先运行 `pod install` 安装高德 iOS 地图 SDK，再用 Xcode 26 或更新版本打开 `Vouser.xcworkspace`，选择 `Vouser` scheme 和 iOS 26 或更新版本的 iPhone 模拟器，按 **Run**。连接 iPhone 时，在 **Signing & Capabilities** 选择你的开发团队。

首次启动带有一趟东京示例旅行。示例提醒只用于展示。点首页右上的加号创建自己的旅行，保存第一条提醒时，系统会请求通知权限。

## Vouser AI

在「我的 → 设置 → 偏好设置 → Vouser AI」填写兼容 OpenAI 的 HTTPS 基础地址（含版本路径）、模型 ID 和 API Key。选择 Chat Completions 或 Responses，核对页面显示的完整请求地址。更改地址时需重新输入密钥。密钥和接口配置一起保存在本机钥匙串。会员也可打开「使用 Vouser 配置」，由现有账户服务器转发请求。部署步骤见 [Vouser AI 服务配置](server/AI.md)。

点击任一主页面顶部的 Vouser AI。可提问、选中当前旅行获取建议，或提供目的地和日期生成计划。默认先预览，再点击「创建旅行卡片」。勾选「本次生成后自动创建旅行卡片」会在本轮返回有效计划时直接创建新旅行，沿用现有旅行数量限制。缺失信息时可继续对话。生成的文字地址还需在地图中确认定位。

可从相册或文件导入图片、PDF、UTF-8 文本。单文件最大 20 MB，PDF 最多 40 页，识别结果最多 6 万字。设备提取文字后可以在发送前修改。附件保留至手动移除或生成卡片。请求包含最近 10 条对话和主动选择的资料，服务商可能保存数据或计费。联网搜索仅适用于支持 web_search 的 Responses 模型。关闭对话会清空应用内本次聊天记录。

## 规划旅行

创建旅行按名称与封面、始发地和目的地、交通方式、日期和班次时间、分日安排、确认六步进行。可以保存草稿，也可以在旅行创建后继续补安排。交通支持飞机、铁路、驾车、巴士、轮渡和步行，可保存车次、航班号、登乘信息和两地时间。对有时长或到达时间的事项，保存时会提示与其他已定时间的事项是否重叠。

地图按天显示地点。地点搜索支持国家或地区筛选、多语言城市别名和经纬度输入。选点后，优先使用地点已有的时区或应用内的时区边界数据匹配 IANA 时区。

选中图钉后，可以用上一站、当天其他地点或自行搜索的地点作为起点。搜索和驾车、步行路线按地区使用已开启的服务，查询失败时可使用公开数据回退。公共交通可通过「打开地图」交给当地地图应用。有开始时刻的安排可以用预计路程和自选缓冲计算出发提醒。

### 地图服务设置

在「我的 → 设置 → 地图数据来源」管理中国大陆和全球服务。中国大陆与全球默认启用「Vouser 配置」：底图使用 Apple 地图，路线分别使用内置高德与 TomTom 服务。也可手动配置高德 Web 服务及 iOS SDK Key，或具有海外权限的 Amap Web 服务及世界地图 iOS SDK Key。高德底图需要同意高德开放平台隐私政策。Key 保存在当前设备钥匙串。

### 地理数据来源

- 城市目录由 [GeoNames cities15000 和行政区数据](https://download.geonames.org/export/dump/readme.txt)生成，适用 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)。目录包含城市名称、别名和中心坐标。
- 离线时区边界由 [Timezone Boundary Builder 2026d](https://github.com/evansiroky/timezone-boundary-builder/releases/tag/2026d)的完整时区数据简化生成，时区数据依 [ODbL](https://opendatacommons.org/licenses/odbl/1-0/)分发。可通过 scripts/build_world_geography.py 重新生成本地数据。
- 默认联网服务用于低频、手动查询。Photon 地址可在 Vouser/Info.plist 中通过 VouserPhotonSearchURL 配置。OSRM 的驾车和步行服务基础地址分别由 VouserDrivingRouteURL、VouserWalkingRouteURL 配置。默认 OSRM 服务由 [FOSSGIS](https://routing.openstreetmap.de/about.html)提供，基于 OpenStreetMap 数据。

本地通知支持多条提前提醒和固定时刻提醒。每项有开始时间的安排可以单独预约锁屏与灵动岛倒计时。实时活动使用 iOS 26 的本地预约，优先预约最近的四项，并受系统实时活动设置限制。班次以手动录入的时间为准，倒计时不会从运营商获取延误或站台变更。

## 验收

- 建立三天旅行，添加含具体时间的活动和待安排活动。长按事项或打开详情菜单可调整顺序。
- 为同一活动保存一条固定提醒和一条提前提醒。编辑活动时间，确认提前提醒跟随变化。删除活动后，确认旧通知取消。关闭系统通知权限后仍可保存行程。
- 建立跨时区、当地日期跨日的航班，检查出发和到达各自的当地时间。
- 从照片导入票券并保存，退出 App 后开启飞行模式，重新打开行程检查订单号和票券。地图导航交由 Apple 地图。
- 在清单中添加模板、勾选项目、编辑自定义项目，重启 App 后确认状态保留。

运行模型检查：

```sh
xcrun swiftc Vouser/Models.swift Vouser/TravelPlanning.swift Vouser/SampleTrip.swift Vouser/WorldGeography.swift Vouser/AIPlan.swift Vouser/AIProvider.swift Tests/ModelChecks.swift -o /tmp/vouser-model-checks
/tmp/vouser-model-checks
```

