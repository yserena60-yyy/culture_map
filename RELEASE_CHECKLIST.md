# Vestige 上线操作清单

分支：`launch-fixes`（2026-12-06）

## 这一轮改了什么

| 文件 | 改动 |
|---|---|
| `supabase/migrations/20261206_security_hardening.sql` | 新增。存储桶只能改删自己上传的文件；`user_profiles` 的 xp/level 不能从 app 修改；打卡由服务器再核一次距离，补打卡必须带本人上传的照片 |
| `lib/check_in_sheet.dart`、`lib/edit_profile_page.dart`、`lib/landmark_detail_page_new.dart` | 图片上传路径改成 `用户id/类别/时间戳.jpg`，配合新的存储规则 |
| `lib/supabase_service.dart` | 打卡时把用户坐标发给服务器；打卡时间改由服务器填写 |
| `lib/main.dart` | 地标先显示在地图上，Wikipedia 摘要之后每次 8 条并行补全；同一片区域和同一词条有缓存；User-Agent 改成真实项目地址 |
| `android/app/build.gradle.kts` | 包名改为 `io.github.yserena60.vestige`；正式包读取 `key.properties` 签名 |
| `android/app/src/main/AndroidManifest.xml` | 删除后台定位权限（app 只在前台用定位，Google Play 对后台定位要额外审核） |
| `ios/Runner.xcodeproj/project.pbxproj` | iOS Bundle ID 同步改为 `io.github.yserena60.vestige` |

## 需要你做的事

### 1. 在 Supabase 运行数据库迁移（约 5 分钟）
1. 打开 Supabase 后台 → SQL Editor → New query。
2. 粘贴 `supabase/migrations/20261206_security_hardening.sql` 全部内容，点 Run。
3. 到 Storage → Policies，看 `user-content` 下面是否还有别的旧规则允许所有登录用户 UPDATE 或 DELETE。如果有，删掉，只保留：
   `Allow public reads`、`user_content_insert_own`、`user_content_update_own`、`user_content_delete_own`。
4. 如果运行时报错说 `stamps` 表没有 `lat` 或 `lng` 列，把报错截图发我。

**顺序很重要**：先运行 SQL，再发布新版 app。运行 SQL 之后，旧版 app 上传图片会失败（旧路径不在用户自己的文件夹里），所以两步最好在同一天完成。

### 2. 在电脑上编译检查（约 10 分钟）
在项目文件夹打开终端：
```
flutter pub get
flutter analyze
flutter run -d chrome
```
`flutter analyze` 如果出现 error（红色），把输出发我。warning 和 info 可以先不管。

在浏览器里测这几项：
- 地图加载地标：标记应该很快出现，简介随后慢慢补全
- 拖动地图再拖回原处：第二次应该立刻显示
- 上传头像、评论配图、补打卡照片
- 在地标 500 米内正常打卡

### 3. 确认包名
现在设成了 `io.github.yserena60.vestige`。**上传到 Google Play 之后就永远不能改**，所以第一次上传前确认一下，想换的话告诉我。

### 4. 生成正式签名密钥（发布 Android 前做）
在终端运行（会问你设置密码）：
```
keytool -genkey -v -keystore %USERPROFILE%\vestige-upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```
然后在 `android/` 文件夹新建 `key.properties`：
```
storePassword=你设置的密码
keyPassword=你设置的密码
keyAlias=upload
storeFile=C:\\Users\\phwan\\vestige-upload.jks
```
- 这个文件已经在 `.gitignore` 里，不会被上传到 GitHub。
- 把 `.jks` 文件和密码备份到 U 盘或密码管理器。
- 之后 `flutter build appbundle` 生成的就是可以上传 Google Play 的正式包。

### 5. 限制 Mapbox token
Mapbox 后台 → Tokens → 编辑当前 token → URL restrictions，加上 `https://yserena60-yyy.github.io`。这只保护网页版；手机版以后可以单独建一个 token。

### 6. Google Play 准备
- 注册开发者账号，一次性 25 美元。
- 新的个人账号要先做封闭测试：至少 12 个测试者连续 14 天，然后才能申请正式发布。现在就可以开始找人，测试者需要 Gmail 账号。

### 7.（可选）关联 GitHub
在 Claude 设置里关联 GitHub 账号后，我可以直接把改动推到 `launch-fixes` 分支，你在电脑上 `git pull` 就行，不用手动复制文件。

## 下一轮（上架合规）
- 评论、故事、照片的举报按钮和屏蔽用户
- 应用内删除账号
- 隐私政策页面
- 详情页标注 Wikipedia 来源（CC BY-SA）和地图署名
- 搜索从 Nominatim 换成 Mapbox Geocoding
- 代码整理：拆分 main.dart，删除空文件和重复页面，合并 SQL 文件
