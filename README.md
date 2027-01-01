# 随身听授权·管理员后台    
账号ID已写死  
只能持有对应ID的令牌可用  
其它令牌看不到后台数据

管理「随身听」授权的小工具，独立 App，跟音乐播放器分开。两个页签：

**设备名单** —— 读写 Cloudflare Worker `sushenting-license` 的 `WHITELIST` 变量，给每台设备单独设到期日，到期自动失效。

**生成卡密** —— 调卡密 Worker 的 `/gen` 接口，按月卡 / 季卡 / 年卡 / 永久批量出卡密，一键复制或分享，生成记录留在本机。

- 令牌只在 App 内输入，存在手机钥匙串，代码里不含任何凭据；账号 ID 写死，别的账号令牌进不来
- 令牌分两处：「设备名单」一把、「生成卡密」一把（可选）。卡密 Worker 用另一把令牌建的就把那把填在卡密页，两把分开存，互不影响
- 卡密口令（ADMIN_TOKEN）默认不用手填：先用卡密页那把令牌、再用名单那把，去 Worker 设置里读明文变量，都读不到才提示手填
- 卡密服务地址默认 `https://wispy-art-113bsushenting-cardkey.ways0520.workers.dev`，换 Worker 时在齿轮里改

构建产物见 Actions 里的 `license-admin-ipa`。
