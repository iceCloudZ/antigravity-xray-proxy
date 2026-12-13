# vendor/

随仓库附带的一份官方 Xray-core 发布包，供 GitHub Releases 下载不通的网络使用。
安装脚本在本机没有 `xray.exe` 时优先用它，并且只在哈希校验通过后才解压。

| 文件 | 说明 |
|---|---|
| `Xray-windows-64.zip` | Xray-core **v26.11.9** 官方发布包，未做任何修改 |
| `SHA256SUMS` | 该 zip 的 SHA256，与 GitHub Release 页面公布的 digest 一致 |

- 来源：<https://github.com/XTLS/Xray-core/releases/tag/v26.11.9>
- SHA256：`1262522266337b824f07beb8e1375786b437683b3890105469088f8e17e0a69d`
- 许可：Xray-core 以 MPL-2.0 发布，许可证原文在 zip 内的 `LICENSE`
- 安装脚本只解压其中的 `xray.exe`，并把许可证另存为安装目录下的 `XRAY-LICENSE.txt`

升级方式：用新版官方 zip 替换本目录下的文件，并同步更新 `SHA256SUMS` 和本页的版本号、哈希。
