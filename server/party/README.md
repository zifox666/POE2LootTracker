# 组队服务端

单个 Go 程序，监听本机 `127.0.0.1:17220`（WebSocket），由反向代理对外提供 HTTPS。数据只保存在内存中。队伍最多 6 人；队员 断线 30 分钟后会被移除，最早入队的人是房主。服务端重启后，仍在队伍中的客户端会用原组队码自动恢复队伍。

## 部署

```bash
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags "-s -w" -o party .
ssh root@HOST 'mkdir -p /opt/poe2-party'
scp party root@HOST:/opt/poe2-party/party.new
scp poe2-party.service root@HOST:/etc/systemd/system/
ssh root@HOST 'mv /opt/poe2-party/party.new /opt/poe2-party/party && chmod 755 /opt/poe2-party/party && systemctl daemon-reload && systemctl enable poe2-party && systemctl restart poe2-party'
```

反向代理把站点根路径转发到 `http://127.0.0.1:17220`，转发 `Upgrade`/`Connection` 头并设置 `X-Real-IP`；使用 Cloudflare 时保留 `CF-Connecting-IP`，限流按真实来源地址计算。

检查：`curl https://loot.newdoublex.space/healthz` 返回 `ok`。

客户端默认地址在 `lib/party_service.dart`，构建时可用 `--dart-define=PARTY_URL=http://127.0.0.1:17220` 覆盖。
