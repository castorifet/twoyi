# twoyi Android 12 客體 ROM（GSI 底座）

這個目錄會產生 twoyi 的 **Android 12L 客體系統**（`rootfs.7z`）。做法是拿現成的映像當底座，
只自己編譯一小部分：

| 來源 | 內容 |
| --- | --- |
| Google 官方 **Android 12L arm64 GSI**（`SQ3A.220705.003.A1`） | 整個 `/system`：framework、App、APEX |
| Google 官方 **Android 12L arm64 模擬器映像** | 只取 `/vendor` 分割區，並刪到只剩不需要硬體的 HAL |
| **自己編譯的約 30 個模組**（`mods/targets.txt`） | bionic、init、libselinux、servicemanager／hwservicemanager／vndservicemanager、vold、goldfish 繪圖驅動、gralloc 2.0 HAL |
| 官方 twoyi 0.5.4 | `libvbinder.so`／`libvhwbinder.so`（閉源的 userspace binder driver） |

只要編譯這些模組，所以不需要完整的 AOSP：精簡版 checkout（`mods/projects.txt`，116 個專案）
加上編譯輸出約 30 GB，在 4 核心機器上大約 1 小時就能編完，**GitHub 免費 runner 就跑得動**。

## 運作方式

twoyi 把整個 Android 當成一般 App 的子行程來跑：沒有 root、沒有 mount namespace、
沒有 kernel binder，也沒有 SELinux 權限。所以必須替換掉下面這些檔案：

| 元件 | 改了什麼 | patch |
| --- | --- | --- |
| **bionic** | 74 個 syscall 改成 `__twoyi_sys_*` 再包一層：① 客體路徑轉成 `/data/data/io.twoyi/rootfs/...`（`/proc`、`/sys` 和少數 `/dev` 直通宿主；`/proc/cmdline`、`/sys/fs/selinux` 這類開機參數則由 rootfs 提供）② `execve` 一律改走 `$TYLOADER` ③ 虛擬 uid/gid/capabilities，`mount`、`chown`、`setxattr(security.*)` 這類操作假裝成功 ④ `/dev/binder`、`/dev/hwbinder` 交給 libvbinder ⑤ `/dev/input/*` 模擬 evdev ⑥ 過濾 `/proc/<pid>/maps`，修正 `/proc/self/exe`，提供假的 `SO_PEERSEC` | `patches/bionic` |
| **init** | twoyi 模式：直接進 second stage、成為 child subreaper、不做 mount namespace／subcontext／cgroup、不等 ueventd；`ro.twoyi.skip_services` 列出的服務不啟動，`ro.twoyi.nowait_props` 列出的屬性不等待；不會因為服務當掉而重開機 | `patches/system/core` |
| **libselinux** | 沒有 selinuxfs 時，`setexeccon` 這類呼叫直接成功 | `patches/external/selinux` |
| **servicemanager／hwservicemanager** | 在自己的行程裡啟動 userspace binder driver，改用阻塞式迴圈 | `patches/frameworks/native`、`patches/system/hwservicemanager` |
| **vold** | 沒有 uevent 也照樣啟動 | `patches/system/vold` |
| **goldfish-opengl** | 新的 `twoyi` 傳輸方式：GL 指令走 unix socket `/opengles`，送到 App 裡的 `libOpenglRender.so`；新增 `gralloc.twoyi`（ashmem 版，因為宿主沒有 goldfish address space） | `patches/device/generic/goldfish-opengl` |
| **loader** | 開源的 userspace exec（`loader/`），取代閉源的 `libloader.so` | — |

模擬器 vendor 原本的 allocator／mapper 3.0 依賴 goldfish address space，所以換成
passthrough 的 gralloc 2.0 HAL 加上 `gralloc.twoyi`（`vendor/etc/vintf/manifest/twoyi-graphics.xml`）。
twoyi 專用的屬性在 `vendor/twoyi.prop`，開機腳本在 `vendor/etc/init/hw/init.twoyi.rc`。

## 精簡了什麼（`scripts/assemble-rootfs.py`）

- **只有 64 位元**：刪掉 `/system/lib`、APEX 裡的 `lib/`、32 位元的 boot image、`app_process32`，
  zygote 改成 `zygote64`。
- **APEX**：刪掉給舊版 vendor 用的 VNDK v28–v31（893 MB），以及 GSI 在 `system_ext/apex`
  另外放的一份重複 APEX；另外刪掉 CellBroadcast。
- **App**：刪掉電話、簡訊、相機、相簿、時鐘、日曆、音樂、Telecom、藍牙、NFC 等 47 個
  （清單在 `REMOVE_APPS`）。
- **WebView 預設刪除**：解開後約 160 MB，在 7z 裡約佔 75 MB。系統開機和內建 App 都不需要它，
  但是內嵌網頁的第三方 App 會無法使用。加上 `--keep-webview`（workflow 的 `keep_webview`）
  就會保留，rootfs.7z 大約會變成 295 MB。
- **字型**：只留 Roboto、等寬字型、Noto Sans CJK 和 emoji。少掉的字型 framework 會自動跳過。
- **vendor**：只留 14 個 HAL 服務（composer、health、gatekeeper、keymaster、power、audio…），
  再依照連結關係刪掉不再被用到的 124 個函式庫，並刪掉對應的 VINTF 宣告。

### 容量

| 項目 | 目標 | 實測 |
| --- | --- | --- |
| rootfs.7z | 175–225 MB | **221.0 MB**（未壓縮 799 MB） |
| APK | 250–300 MB | 約 rootfs.7z + 15 MB ≈ 236 MB |

rootfs.7z 落在目標範圍內時，APK 一定會比 250 MB 小，兩個目標沒辦法同時成立。
保留 WebView 的話，APK 大約是 310 MB。

## 建置

### GitHub Actions

`.github/workflows/rom.yml`（**ROM (Android 12)**）：可以手動執行，`rom/` 底下的檔案有改動、
push 到 `main` 時也會自動執行。使用 `ubuntu-22.04` 一般 runner，ccache 會保留給下一次用。
建置完的 `rom` artifact 裡有 `rootfs.7z`、`rom.ini`、`size-report.txt`。

接著手動執行 **App** workflow，把 ROM 那次執行的 run id 填進 `rom_run_id`，就會打包出 APK。

### 在自己的機器上

需要：x86_64 Linux、約 40 GB 硬碟、`repo`、`7z`、`debugfs`（e2fsprogs）、`simg2img`、`readelf`。

```bash
rom/scripts/build-rom.sh            # 或加 --keep-webview
```

上面這一步等於依序執行下面五個步驟：

```bash
rom/scripts/fetch-base.sh           # GSI、模擬器映像、官方 APK（會驗證 sha256）
```

```bash
rom/scripts/mods-sync.sh            # 精簡版 AOSP checkout，並套用 rom/patches
```

```bash
rom/scripts/mods-build.sh           # 編譯 mods/targets.txt 列出的模組
```

```bash
python3 rom/scripts/assemble-rootfs.py --gsi rom/out/base/gsi.zip --emulator rom/out/base/emulator.zip --mods ~/aosp-twoyi-mods/out/target/product/twoyi_mods --vbinder rom/out/base/vbinder --out rom/out/rootfs
```

```bash
rom/scripts/pack-rootfs.sh rom/out/rootfs
```

最後把 `rom/out/rootfs.7z` 和 `rom/out/rom.ini` 放進 `app/src/main/assets/`。

## 驗證狀態

已經驗證：

- 7 個 patch 能乾淨地套進 `android-12.1.0_r11`，所有替換模組都在精簡 tree 裡**實際編譯成功**。
- 組裝和打包完整跑過，產生 221 MB 的 rootfs.7z；組裝時會檢查 vendor 的函式庫依賴，
  目前沒有缺漏。
- 在 x86 主機上用 qemu-aarch64 跑「GSI＋我們的 bionic＋loader」，以下都正常：
  路徑轉換、`/proc/cmdline` 來自 rootfs、`/proc/self/exe` 回報客體路徑、shell 透過 loader
  執行子程式、建立和讀取 symlink、`cd`／`pwd`。
- Android 12 的 init 在 qemu 上啟動成功：完成屬性初始化（套用了 `zygote64` 和
  arm64-only 設定）、建立 property_service、讀取 `/vendor/etc/init/hw/init.twoyi.rc`
  等設定檔。
- 驗證過程中發現並修好了三個真機上會出事的問題：`libc_twoyi` 缺 `apex_available`、
  預先建立的 `/dev/__properties__` 會讓 scudo 在 MTE 處理器上壞掉、
  `fsetxattr(security.selinux)` 失敗會讓 init abort。

尚未驗證（需要 arm64 Android 手機）：

1. **libvbinder（8.1 版）跟 Android 12 libbinder 能不能搭配**：qemu 測不了，因為它需要
   真的 Android 宿主。
2. **App 裡的舊版 `libOpenglRender.so` 跟 Android 12 的 GL encoder 相不相容**，
   以及畫面能不能顯示。
3. zygote／system_server 能不能開機完成；netd／DNS 能不能運作；vold 的儲存空間能不能用。
4. 音訊會用模擬器的 audio HAL，宿主上很可能沒有聲音。

## 除錯

- 客體 init 的輸出會寫到 `/data/data/io.twoyi/log.txt`。
- 某個服務一直當掉時，可以先把它加進 `vendor/twoyi.prop` 的 `ro.twoyi.skip_services`。
- 不用手機也能測：在 x86 Linux 上註冊 `qemu-aarch64-static` 的 binfmt，把
  `/data/data/io.twoyi/rootfs` 連到 rootfs，再執行
  `rom/out/loader -T /data/data/io.twoyi/rootfs/system/bin/sh /system/bin/sh sh`。
  loader 可以用 `rom/loader/build.sh rom/out/loader` 編出來。
