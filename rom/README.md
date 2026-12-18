# twoyi Android 12 客體 ROM（GSI 底座）

這個目錄會產生 twoyi 的 **Android 12L 客體系統**（`rootfs.7z`）。做法是拿現成的映像當底座，
只自己編譯一小部分：

| 來源 | 內容 |
| --- | --- |
| Google 官方 **Android 12L arm64 GSI**（`SQ3A.220705.003.A1`） | 整個 `/system`：framework、App、APEX |
| Google 官方 **Android 12L arm64 模擬器映像** | 只取 `/vendor` 分割區，並刪到只剩不需要硬體的 HAL |
| **自己編譯的 32 個模組**（`mods/targets.txt`） | bionic、init、linkerconfig、libselinux、servicemanager／hwservicemanager／vndservicemanager、vold、goldfish 繪圖驅動、gralloc 2.0 HAL |
| 官方 twoyi 0.5.4 | `libvbinder.so`／`libvhwbinder.so`（閉源的 userspace binder driver） |

只要編譯這些模組，所以不需要完整的 AOSP：精簡版 checkout（`mods/projects.txt`，117 個專案）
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
- **App**：刪掉電話、簡訊、相機、相簿、時鐘、日曆、音樂、Telecom、藍牙、NFC、列印等 50 個
  （清單在 `REMOVE_APPS`）。
- **音效**：鈴聲／通知音／鬧鐘音只留系統預設的那幾個（約省 9 MB）。
- **WebView 預設刪除**：解開後約 160 MB，在 7z 裡約佔 75 MB。系統開機和內建 App 都不需要它，
  但是內嵌網頁的第三方 App 會無法使用。加上 `--keep-webview`（workflow 的 `keep_webview`）
  就會保留，rootfs.7z 大約會變成 295 MB。
- **字型**：只留 Roboto、等寬字型、Noto Sans CJK、符號和 emoji。少掉的字型 framework 會自動跳過。
- **vendor**：只留 14 個 HAL 服務（composer、health、gatekeeper、keymaster、power、audio…），
  再依照連結關係刪掉不再被用到的 124 個函式庫，並刪掉對應的 VINTF 宣告。

### 容量

| 項目 | 目標 | 實測 |
| --- | --- | --- |
| rootfs.7z | 175–225 MB | **220.6 MB**（GitHub Actions 實測；未壓縮 788 MB） |
| APK | 250–300 MB | **228.6 MB**（GitHub Actions 實測，debug 版） |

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

- 7 個 patch 能乾淨地套進 `android-12.1.0_r11`。所有替換模組（36 個檔案）都在精簡 tree 裡
  **實際編譯成功**。
- 組裝和打包都完整跑過；GitHub Actions 上的 ROM workflow 也從頭到尾跑成功（約 18 分鐘，有 ccache 時）；組裝時會檢查 vendor 的函式庫依賴，
  目前沒有缺漏。
- 在 x86 上用 qemu-aarch64 **實際開機**（binfmt，CPU 模擬 Cortex-A72）：
  - init 跑完整個開機流程（early-init → post-fs-data → zygote-start → boot）。
  - servicemanager、hwservicemanager、vndservicemanager 在自己的行程裡跑 libvbinder，
    其他行程透過它做 binder IPC（`service list` 有回應）。
  - logd、vold、netd、keystore2、statsd、credstore 和 vendor 的 HAL 都能常駐：
    keymaster、gatekeeper、health、power、lights、suspend、hidl allocator。
  - **zygote 載入 ART，並完成整個 Java framework 的 preload**。
  - 卡在 surfaceflinger、gralloc、HWC：它們需要 App 端 `libOpenglRender.so` 提供的
    `/opengles`，只有在手機上才有。surfaceflinger 一重啟就會連帶重啟 zygote，所以 qemu 上
    到不了 system_server。
- 透過這個測試找到並修好的問題：loader 處理「沒有檔案內容的 LOAD 段」時出錯、
  vbinder 的裝置名稱和 socket 目錄（`/dev/vbinder`、`/dev/binderfs/{hw,vnd}binder`）、
  `fsetxattr(security.*)`、`PR_CAPBSET_READ` 造成無窮迴圈、`SO_PEERSEC`、
  service manager 的 SELinux 檢查、靜態連結的 linkerconfig（改成用我們的 bionic 編譯）、
  `/apex` 必須是真的目錄、預先建立 `/dev/__properties__` 造成的 scudo 問題、
  GSI 的 `init.vndk-nodef.rc` 會觸發重開機。

尚未驗證（需要 arm64 Android 手機）：

1. **畫面**：App 裡的舊版 `libOpenglRender.so` 跟 Android 12 的 GL encoder、`gralloc.twoyi`、
   `hwcomposer.ranchu` 能不能搭配。
2. system_server 之後的流程：開機完成、App 安裝、儲存空間、網路與 DNS。
3. **有 MTE 的手機**（CPU 有 `HWCAP2_MTE`，例如部分 Pixel 8 以後的機種）：在 qemu 裡把 MTE
   打開時，zygote 存取帶標記的指標會 SIGSEGV。這是不是 qemu 才有的問題，還要在實機上確認。
4. 音訊：模擬器的 audio HAL 在宿主上很可能沒有聲音。

## 除錯

- **開機流程**：開機完成時，客體的 `/vendor/bin/twoyi_notify` 會透過抽象 socket
  `@TWOYI_SOCK` 送 `BOOT_COMPLETED` 給 App（原本 8.1 ROM 是由改過的 system_server 送的）。
  Android 12 ROM 的 App 最多等 5 分鐘，8.1 ROM 是 15 秒。
- **拿 log**：App 的「設定 → 傳送日誌」產生的 bugreport.zip 裡有：
  - `kmsg.txt`／`last_kmsg.txt`：客體 init 的輸出。
  - `guest_logcat_now.txt`：客體的 logcat（客體正在執行時）。
  - `guest_logcat.txt`：上一次開機逾時當下存下來的客體 logcat。
  - 客體的 tombstones 和 dropbox。

- 客體 init 的輸出會寫到 `/data/data/io.twoyi/log.txt`。
- 某個服務一直當掉時，可以先把它加進 `vendor/twoyi.prop` 的 `ro.twoyi.skip_services`。
- 不用手機也能測：在 x86 Linux 上註冊 `qemu-aarch64-static` 的 binfmt，把 rootfs 放在
  `/data/data/io.twoyi/rootfs`（要是真的目錄，不能是 symlink）。`pack-rootfs.sh` 加上
  `TWOYI_NO_7Z=1` 可以跳過壓縮。之後執行
  `rom/out/loader -T /data/data/io.twoyi/rootfs/system/bin/sh /system/bin/sh sh`。
  loader 可以用 `rom/loader/build.sh rom/out/loader` 編出來。
