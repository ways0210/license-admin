import Foundation

/// App 内置的授权校验 Worker 脚本（标准版）。
///
/// 保存白名单时直接把这个脚本连同新的 WHITELIST 一起部署，
/// 不再去读线上源码——那一步接口时好时坏，读错了还会把脚本传坏。
enum EmbeddedWorkerScript {
    static let fileName = "worker.js"

    static let source = #"""
// 随身听 · 设备授权校验（Cloudflare Worker）
//
// 作用：App 启动时拿自己的设备码来问一句「这台准不准」，
// 只有你在 Cloudflare 后台白名单里加过的设备才放行。
//
// 部署完记得在 Settings → Variables and Secrets 里加变量：
//   WHITELIST = 允许的设备码，多个用逗号或换行隔开
//               带期限的写法：设备码@2027-03-31（那天之后自动失效）
//               不带日期的写法：设备码（永久有效）
//   BLACKLIST = 拉黑的设备码（可选，优先级最高）
//   ENABLED   = 1（改成 0 等于临时全部放行，万一出问题不至于把自己锁在外面）

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const headers = {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      "Access-Control-Allow-Origin": "*",
    };

    const reply = (obj) => new Response(JSON.stringify(obj), { headers });

    const parseList = (raw) =>
      String(raw || "")
        .toLowerCase()
        .split(/[\s,;，；]+/)
        .map((s) => s.trim())
        .filter(Boolean);

    // 一条记录可以写成 "设备码" 或 "设备码@2027-03-31"
    const toEntry = (item) => {
      const parts = item.split("@");
      return { code: (parts[0] || "").trim(), exp: (parts[1] || "").trim() };
    };

    if (url.pathname === "/check") {
      // 总开关：临时全放行
      if (String(env.ENABLED ?? "1") === "0") {
        return reply({ ok: true, reason: "open" });
      }

      const device = String(url.searchParams.get("device") || "").trim().toLowerCase();
      if (!device) {
        return reply({ ok: false, reason: "missing" });
      }

      // 黑名单优先，踢人用
      const black = parseList(env.BLACKLIST).map(toEntry).map((e) => e.code);
      if (black.includes(device)) {
        return reply({ ok: false, reason: "blocked" });
      }

      const hit = parseList(env.WHITELIST).map(toEntry).find((e) => e.code === device);
      if (!hit) {
        return reply({ ok: false, reason: "unknown" });
      }

      // 有写日期就检查有没有过期，按北京时间当天 23:59:59 算
      if (hit.exp) {
        const deadline = Date.parse(hit.exp + "T23:59:59+08:00");
        if (Number.isNaN(deadline)) {
          return reply({ ok: false, reason: "baddate", until: hit.exp });
        }
        if (Date.now() > deadline) {
          return reply({ ok: false, reason: "expired", until: hit.exp });
        }
      }

      return reply({ ok: true, reason: "ok", until: hit.exp || null });
    }

    return reply({ ok: true, service: "sushenting-license" });
  },
};
"""#
}
