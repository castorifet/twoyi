# twoyi Android 12 客體 ROM

這個目錄是 twoyi 的 **Android 12（AOSP `android-12.1.0_r27`）客體系統**原始碼：
patch、device tree、userspace loader 和建置／打包腳本。原版 twoyi 只公開了 App，
內建的 Android 8.1 ROM 一直是閉源的，所以這裡是從頭重做的實作。

> **狀態：尚未在實機上開機驗證。** 已經驗證的部分見〈驗證狀態〉。第一次在手機上
> 開機，幾乎一定要照〈除錯〉那節修幾輪。

## 運作方式

twoyi 把整個 Android 當成一般 App 的子行程來跑：沒有 root、沒有 mount namespace、
沒有 kernel binder，也沒有 SELinux 權限。8.1 ROM 是靠一套魔改過的 bionic 做到的，
這裡在 Android 12 上把同一套機制重新實作一次：

| 元件 | 作用 | 位置 |
| --- | --- | --- |
| **bionic** | 把 73 個 syscall stub 換成 `__twoyi_sys_*`，外面包一層：① 客體絕對路徑轉成 `/data/data/io.twoyi/rootfs/...`（`/proc`、`/sys` 和少數 `/dev` 直通宿主；`/sys/fs/selinux` 被藏起來，所以 libselinux 會回報 SELinux 已停用）② `execve` 一律改走 `$TYLOADER` ③ 虛擬 uid/gid/capabilities；`mount`、`chown`、`unshare` 這類操作假裝成功 ④ `/dev/binder`、`/dev/hwbinder` 交給 libvbinder ⑤ `/dev/input/*` 如果是 App 提供的 socket，就模擬 evdev ioctl ⑥ 過濾 `/proc/<pid>/maps`，修正 `/proc/self/exe` | `patches/bionic` |
| **init** | 「twoyi 模式」（環境變數有 `TYLOADER` 時）：直接進 second stage、成為 child subreaper、不建 mount namespace／subcontext／cgroup、不等 ueventd；`ro.twoyi.skip_services` 列出的服務不啟動，`ro.twoyi.nowait_props` 列出的屬性不等待；不會因為服務當掉就重開機 | `patches/system/core` |
| **libselinux** | 沒有 selinuxfs 時，`setexeccon` 這類呼叫直接成功，`selinux_status_*` 不會失敗 | `patches/external/selinux` |
| **servicemanager / hwservicemanager** | 在自己的行程裡啟動 userspace binder driver（`android_twoyi_binder_driver_main`），改成阻塞式 binder 迴圈 | `patches/frameworks/native`、`patches/system/hwservicemanager` |
| **vold** | 收不到 uevent 也照樣啟動（system_server 少了 vold 會 NPE） | `patches/system/vold` |
| **goldfish-opengl** | 新增 `ro.boot.qemu.gltransport=twoyi`：renderControl／GLES 走 unix socket `/opengles`，對接 App 裡的 `libOpenglRender.so`；新增 `gralloc.twoyi`（ashmem + `rcUpdateColorBuffer`，因為宿主沒有 goldfish address space） | `patches/device/generic/goldfish-opengl` |
| **loader** | 開源的 userspace exec，取代 8.1 ROM 用的閉源 `libloader.so`：用法是 `loader -T <宿主路徑> <客體路徑> argv...`，它會在 rootfs 裡找到 interpreter（`/system/bin/linker64`）並載入、重建 auxv，也會處理 `#!` 腳本 | `loader/` |
| **libvbinder / libvhwbinder** | userspace binder driver。**閉源**，建置時從官方 0.5.4 APK 抽出來（`scripts/fetch-prebuilts.sh`），不會放進 repo | `device/.../prebuilt` |
| **device tree** | `twoyi_arm64`：只有 64 位元、APEX 攤平、精簡套件、軟體 HAL | `device/twoyi/twoyi_arm64` |

App 端的改動：`RomManager` 會讀 `rom.ini` 裡的 `android=12`／`loader=twoyi`，
改用 `libtwoyi_loader.so`。`/init` 不存在時，`app/rs/src/lib.rs` 會透過 loader 啟動
`/system/bin/init`（Android 12 的 init 是動態連結的）。另外，每次開機都會清空 `dev/vid`。

## 精簡了什麼

- **只有 64 位元**（沒有任何 32 位元函式庫和 zygote32）。
- 只 dexpreopt boot image 和 system_server；App 在裝置上 verify／JIT。
- 從 `base_system.mk` 拿掉了 48 個模組：recovery／OTA／GSI、snapuserd、perfetto／traced、
  incidentd、iorapd、e2fsprogs、test shim、legacy VPN、watchdog 等等（清單寫在
  `twoyi_base_system.mk` 開頭）。
- 只留下這些 App：Launcher3、SystemUI、Settings、LatinIME、DocumentsUI、WebView、
  幾個 provider。沒有電話、藍牙、Wi-Fi、NFC、相機 App、列印 App。
- 字型只留 Roboto、Noto CJK 和 emoji（中日韓可以正常顯示，其他文字系統會變成方塊）。
- 打包時再刪掉 NOTICE、斷字資料、語音辨識資料、測試二進位檔（`scripts/pack-rootfs.sh` 的 `trim`）。
- APEX 沒有刪：boot classpath 依賴它們，刪了系統開不了機。

想再刪：`twoyi_arm64.mk` 的 App 清單和 `pack-rootfs.sh` 的 `trim` 都可以直接改。
WebView 大約佔 rootfs.7z 的 35–40 MB。

### 容量目標

目標是 rootfs.7z **175–225 MB**、APK **250–300 MB**。`size-report.txt` 會依這兩個目標
標出 OK 或 OUTSIDE TARGET。

參考值：官方 8.1 系統（605 MB）用同樣的 7z 參數壓出來是 183.5 MB。Android 12 的
ART／i18n／VNDK APEX 都比較大，**實際大小要等第一次建置完才知道**，可能會超過上限。

APK 大約是 rootfs.7z 再加 15–20 MB，所以 rootfs.7z 落在 175–225 MB 的話，APK 會是
190–245 MB，跟「APK 250–300 MB」這個目標沒辦法同時成立。打包報告會把兩個數字都列出來。

## 建置

需要：x86_64 Linux、**250 GB 以上的硬碟**、32 GB 以上的 RAM（16 GB 加 swap 勉強可以）、
`repo`、`7z`、AOSP 12 的建置相依套件。

```bash
rom/scripts/sync.sh            # AOSP_DIR，預設 ~/aosp-twoyi；淺層 clone 約 40 GB
```

```bash
rom/scripts/fetch-prebuilts.sh # 從官方 APK 抽出 libvbinder
```

```bash
rom/scripts/apply-patches.sh   # 放入 device/twoyi，套用 rom/patches（可以重複執行）
```

```bash
rom/scripts/build.sh           # lunch twoyi_arm64-user && m
```

```bash
rom/scripts/pack-rootfs.sh     # 產生 rom/out/rootfs.7z、rom.ini、size-report.txt
```

最後把 `rom/out/rootfs.7z` 和 `rom/out/rom.ini` 複製到 `app/src/main/assets/`，照原本的
方式建置 App 即可。Gradle 會自動建置 loader（`twoyiLoaderBuild` 工作，需要 NDK）。

環境變數：`AOSP_DIR`、`TWOYI_LUNCH`（預設 `twoyi_arm64-user`，除錯用
`twoyi_arm64-userdebug`）、`BUILD_JOBS`、`TWOYI_OUT`。

### GitHub Actions

- **Loader**（`loader.yml`）：每次 push 都會用 qemu-aarch64 測試 loader。
- **App**（`app.yml`）：建置 APK。手動執行時可以填 `rom_run_id`，用某次 ROM 建置的
  rootfs.7z；沒填就用官方 8.1 ROM，可以拿來測試 App 端的改動有沒有壞。
- **ROM (Android 12)**（`rom.yml`）：只能手動觸發，而且 workflow 檔要在**預設分支**上
  才會出現在 Actions 頁面。GitHub 一般的 runner（約 14 GB 加 70 GB 硬碟、6 小時上限）
  **跑不完 AOSP**，所以要指定 self-hosted runner 或 larger runner 的 label（`runner`
  輸入）。preflight 會先檢查硬碟空間，不夠就直接停止，除非勾選 `force`。ccache 會在
  不同次執行之間保留：建置跑到 `build_minutes` 就停下來存 ccache，重新執行會接著做。

## 驗證狀態

已經驗證：

- 7 個 patch 都能用 `git am` 乾淨地套到原版 `android-12.1.0_r27`。
- 改過的 `SYSCALLS.TXT` 能用 bionic 的 `gensyscalls.py` 產生 arm64 stub；被移除的 73 個
  stub 全都有對應的 wrapper。
- `twoyi.cpp` 用 bionic 的標頭檔做語法檢查時，沒有錯誤也沒有警告（`-Wall -Wextra`）。
  `device_info` 是 896 bytes，跟 Rust 端一致。
- loader 在 qemu-aarch64 下能跑動態連結（glibc）、靜態、static-pie 程式和 `#!` 腳本，
  **也能跑官方 8.1 ROM 的真實 bionic 程式**（`toybox`）。
- `pack-rootfs.sh` 在假的建置輸出上整個流程都跑過一次。
- `cargo check --target aarch64-linux-android` 通過，workflow 通過 actionlint。

尚未驗證（需要建置機和 arm64 手機）：

1. **AOSP 能不能完整建置**：產品清單裡的模組名稱、`gralloc_old.cpp` 在 SDK 31 下能不能
   編譯、64 位元限定的設定。
2. **libvbinder（8.1 版）跟 Android 12 libbinder 能不能搭配**：ioctl 介面是穩定的，
   Android 12 新增的 ioctl 失敗時 libbinder 會自己退回舊做法，但 `driver_main` 的參數
   和 vndbinder 怎麼區分，都是從反組譯推出來的。
3. **宿主的 `libOpenglRender.so`（舊版 emugl）跟 Android 12 的 encoder 相不相容**：
   Android 12 的 encoder 會依照宿主回報的 feature 退回舊協定，`hwcomposer.ranchu`
   在沒有 host composition 時會改用 `rcFBPost`。
4. **netd／DNS**：netd 需要 iptables 和 BPF。如果 netd 起不來，DNS 會失效。
5. **儲存空間**：vold 在沙盒裡只能用假的 bind mount，`/storage/emulated/0` 是在
   init.twoyi.rc 裡用 symlink 指到 `/data/media/0`。
6. **uid 虛擬化**：`/proc/<pid>/status` 看到的還是宿主 uid。如果某個 pid 被重複使用、
   卻沒有重新設定身分，`dev/vid` 裡可能留著舊資料（App 每次開機會清空這個目錄）。
7. **音訊**：目前是 stub HAL，沒有聲音輸出到宿主。

## 除錯

- 客體 init 的 stdout／stderr 會寫到 `/data/data/io.twoyi/log.txt`（App 也會顯示）。
- 要用 `twoyi_arm64-userdebug` 的話，可以把 `adbd` 從 `ro.twoyi.skip_services` 拿掉，
  並設定 `service.adb.tcp.port=5555`。注意：任何連得到手機的人都能連上這個 adbd。
- 可以從宿主檢查 `rootfs/dev/socket`、`rootfs/dev/__properties__`、`rootfs/dev/vid`，
  也可以看 `/data/data/io.twoyi/socket`（vbinder 的 socket）。
- 某個服務一直當掉時，可以先把它加進 `ro.twoyi.skip_services`，讓開機繼續往下走。
