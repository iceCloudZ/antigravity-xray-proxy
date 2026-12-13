# -*- coding: utf-8 -*-
"""香港住宅环境浏览器（Playwright 持久化上下文）

时区 / 语言 / 代理 / WebRTC 一次配好，独立 profile，不影响系统设置。

环境变量：
  RESI_PROXY   代理地址，默认 http://127.0.0.1:7891
  HK_PROFILE   profile 目录，默认 ~/resi/pw-profile
  HK_HEADLESS  设为 1 则无头运行（自检用）
"""
import os

from playwright.sync_api import sync_playwright

PROXY = os.environ.get("RESI_PROXY", "http://127.0.0.1:7891")
PROFILE = os.environ.get(
    "HK_PROFILE", os.path.join(os.path.expanduser("~"), "resi", "pw-profile")
)
CHECK_URL = "https://ip.decodo.com/json?provider=IPinfo"


def main():
    headless = os.environ.get("HK_HEADLESS") == "1"
    with sync_playwright() as p:
        ctx = p.chromium.launch_persistent_context(
            PROFILE,
            headless=headless,
            locale="zh-HK",
            timezone_id="Asia/Hong_Kong",
            proxy={"server": PROXY},
            viewport={"width": 1440, "height": 900},
            args=["--force-webrtc-ip-handling-policy=disable_non_proxied_udp"],
        )
        try:
            page = ctx.pages[0] if ctx.pages else ctx.new_page()
            page.goto(CHECK_URL, timeout=60000)
            print(page.inner_text("body"))
            print(page.evaluate(
                "() => ({lang: navigator.language, "
                "langs: navigator.languages, "
                "tz: Intl.DateTimeFormat().resolvedOptions().timeZone})"
            ))
            if headless:
                return
            page.wait_for_event("close", timeout=0)
        finally:
            ctx.close()


if __name__ == "__main__":
    main()
