#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""KonomiTV Viewer の自動テスト (シミュレータ確認) 用の仮サーバー。

アプリが実際に使う入口だけを、固定の材料で返す小さなサーバー。
Python の標準機能だけで書いてある (追加の部品は要らない)。
実在のサーバー情報・認証情報は一切含まない。番組名なども
テスト専用の作り物。

使い方: python3 stub_server.py [ポート番号]  (既定 18080)
"""

import json
import os
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlparse, parse_qs

HERE = os.path.dirname(os.path.abspath(__file__))
MEDIA_DIR = os.path.join(HERE, "media")

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 18080

# 録画番組の材料 (形はアプリ側 Models.swift の読み取りに合わせる)。
PROGRAM_1 = {
    "id": 1,
    "recorded_video": {
        "id": 1,
        "status": "Recorded",
        "duration": 1800.0,
        "file_size": 1408000,
        "video_codec": "H.265",
        "video_resolution_width": 640,
        "video_resolution_height": 360,
    },
    "channel": {
        "id": "gr001",
        "display_channel_id": "GR001",
        "name": "テスト放送",
        "type": "GR",
        "channel_number": "1",
    },
    "title": "スモークテスト番組",
    "description": "自動テスト用の番組です。",
    "genres": [{"major": "その他", "middle": "その他"}],
    "detail": {},
    "is_partially_recorded": False,
    "start_time": "2026-11-20T19:00:00+09:00",
    "end_time": "2026-11-20T19:30:00+09:00",
    "duration": 1800.0,
    "is_protected": False,
    "watched_ratio": 0.0,
    "recording_start_margin": 0.0,
}

PROGRAM_2 = dict(PROGRAM_1)
PROGRAM_2["id"] = 2
PROGRAM_2["recorded_video"] = dict(PROGRAM_1["recorded_video"])
PROGRAM_2["recorded_video"]["id"] = 2
PROGRAM_2["title"] = "スモークテスト番組2"
PROGRAM_2["start_time"] = "2026-11-20T20:00:00+09:00"
PROGRAM_2["end_time"] = "2026-11-20T20:30:00+09:00"

PROGRAMS = {1: PROGRAM_1, 2: PROGRAM_2}

# 過去ログコメントの材料 (時刻は再生位置の秒数)。
COMMENTS = [
    {"time": 1.0 + i * 1.5, "type": "right", "size": "medium",
     "color": "#FFFFFF", "author": "テスト", "text": "テストコメント%d" % (i + 1)}
    for i in range(10)
]

STORAGE_STATUS = {
    "total_bytes": 1099511627776,
    "used_bytes": 549755813888,
    "free_bytes": 549755813888,
    "recordings_bytes": 1408000,
}

EMPTY_CHANNELS = {"GR": [], "BS": [], "CS": [], "CATV": [], "SKY": [], "BS4K": []}

def sample_channels():
    """撮影用の見本チャンネル。カテゴリ切り替え (地デジ/BS) と
    局のタイルを出すための材料で、環境変数 STUB_SAMPLE_CHANNELS=1
    のときだけ /api/channels で返す (通常のスモークテストでは
    今までどおり空を返す)。番組の時刻は実行時点から決める。"""
    from datetime import datetime, timedelta, timezone
    jst = timezone(timedelta(hours=9))
    now = datetime.now(jst)
    fmt = "%Y-%m-%dT%H:%M:%S+09:00"
    start = (now - timedelta(minutes=20)).strftime(fmt)
    end = (now + timedelta(minutes=40)).strftime(fmt)
    next_end = (now + timedelta(minutes=100)).strftime(fmt)

    def program(title, s, e):
        return {"title": title, "description": "撮影テスト用の番組です。",
                "start_time": s, "end_time": e, "duration": 3600.0}

    def channel(cid, dcid, name, ctype, number):
        return {
            "id": cid, "display_channel_id": dcid, "name": name,
            "type": ctype, "channel_number": number,
            "jikkyo_force": 10, "viewer_count": 2,
            "is_display": True, "is_watchable": True,
            "program_present": program("撮影テスト番組", start, end),
            "program_following": program("次の撮影テスト番組", end, next_end),
        }

    return {
        "GR": [channel("gr001", "GR001", "撮影テスト放送", "GR", "011"),
               channel("gr002", "GR002", "撮影テスト放送2", "GR", "021")],
        "BS": [channel("bs001", "BS001", "撮影テストBS", "BS", "101")],
        "CS": [], "CATV": [], "SKY": [], "BS4K": [],
    }



def sample_timetable(query):
    """撮影用の番組表。要求された範囲 (start_time 〜 end_time) に
    合わせて、30分刻みの番組を返す。環境変数 STUB_SAMPLE_CHANNELS=1
    のときだけ使う (通常のスモークテストでは今までどおり 404)。
    チャンネルの種別 (channel_type) が指定されたら、その種別だけ返す。"""
    from datetime import datetime, timedelta, timezone
    jst = timezone(timedelta(hours=9))
    fmt = "%Y-%m-%dT%H:%M:%S+09:00"

    def parse(value, fallback):
        try:
            return datetime.fromisoformat(value)
        except (TypeError, ValueError):
            return fallback

    now = datetime.now(jst)
    start = parse(query.get("start_time", [None])[0],
                  now.replace(hour=4, minute=0, second=0, microsecond=0))
    end = parse(query.get("end_time", [None])[0], start + timedelta(days=1))
    channel_type = query.get("channel_type", [None])[0]

    def channel(cid, dcid, name, ctype, number):
        programs = []
        t = start
        index = 0
        while t < end:
            e = t + timedelta(minutes=30)
            program = {
                "id": "%s-%d" % (cid, index),
                "channel_id": cid,
                "title": "番組表テスト番組 %02d:%02d" % (t.hour, t.minute),
                "description": "撮影テスト用の番組です。",
                "start_time": t.strftime(fmt),
                "end_time": e.strftime(fmt),
                "duration": 1800.0,
                "genres": [{"major": "その他", "middle": "その他"}],
            }
            # 最初の局の最初の番組だけ、予約済みの印を付ける
            # (番組表の予約の塗りを確認するため)。
            if cid == "gr001" and index == 0:
                program["reservation"] = {
                    "id": 1, "status": "Reserved",
                    "recording_availability": "Full",
                }
            programs.append(program)
            t = e
            index += 1
        return {"channel": {"id": cid, "display_channel_id": dcid,
                            "name": name, "type": ctype,
                            "channel_number": number},
                "programs": programs}

    channels = [
        channel("gr001", "GR001", "撮影テスト放送", "GR", "011"),
        channel("gr002", "GR002", "撮影テスト放送2", "GR", "021"),
        channel("bs001", "BS001", "撮影テストBS", "BS", "101"),
    ]
    if channel_type:
        channels = [c for c in channels
                    if c["channel"]["type"] == channel_type]
    return {
        "channels": channels,
        "date_range": {
            "earliest": (start - timedelta(days=7)).strftime(fmt),
            "latest": (end + timedelta(days=7)).strftime(fmt),
        },
    }


def sample_reservations():
    """撮影用の録画予約。明日の番組を2件。環境変数
    STUB_SAMPLE_CHANNELS=1 のときだけ使う。土台 (EDCB) の応答と
    セットで、予約一覧が開けるようにする。"""
    from datetime import datetime, timedelta, timezone
    jst = timezone(timedelta(hours=9))
    fmt = "%Y-%m-%dT%H:%M:%S+09:00"
    now = datetime.now(jst)
    record_settings = {
        "is_enabled": True,
        "priority": 2,
        "recording_folders": [{
            "recording_folder_path": "/recordings",
            "recording_file_name_template": None,
            "is_oneseg_separate_recording_folder": False,
        }],
        "recording_mode": "SpecifiedService",
        "caption_recording_mode": "Default",
        "data_broadcasting_recording_mode": "Default",
        "post_recording_mode": "Default",
        "is_event_relay_follow_enabled": True,
        "is_exact_recording_enabled": False,
        "is_oneseg_separate_output_enabled": False,
        "is_sequential_recording_in_single_file_enabled": False,
    }

    def reservation(rid, hour, title):
        start = (now + timedelta(days=1)).replace(
            hour=hour, minute=0, second=0, microsecond=0)
        end = start + timedelta(hours=1)
        return {
            "id": rid,
            "channel": {"id": "gr001", "display_channel_id": "GR001",
                        "name": "撮影テスト放送", "type": "GR",
                        "channel_number": "011"},
            "program": {
                "id": "gr001-res-%d" % rid,
                "channel_id": "gr001",
                "title": title,
                "description": "撮影テスト用の予約番組です。",
                "start_time": start.strftime(fmt),
                "end_time": end.strftime(fmt),
                "duration": 3600.0,
            },
            "is_recording_in_progress": False,
            "recording_availability": "Full",
            "comment": "",
            "scheduled_recording_file_name": "撮影テスト予約%d.m2ts" % rid,
            "estimated_recording_file_size": 1408000,
            "record_settings": record_settings,
        }

    reservations = [
        reservation(1, 19, "予約テスト番組"),
        reservation(2, 21, "予約テスト番組2"),
    ]
    return {"total": len(reservations), "reservations": reservations}


def playlist_body(session_id):
    """見本の区切り3つ分を指す再生リスト (実物の書き方に合わせる)。"""
    lines = [
        "#EXTM3U",
        "#EXT-X-VERSION:3",
        "#EXT-X-TARGETDURATION:6",
        "#EXT-X-MEDIA-SEQUENCE:0",
        "#EXT-X-PLAYLIST-TYPE:VOD",
    ]
    for seq in range(3):
        lines.append("#EXTINF:6.000000,")
        lines.append("segment?session_id=%s&sequence=%d" % (session_id, seq))
    lines.append("#EXT-X-ENDLIST")
    lines.append("")
    return "\n".join(lines).encode("utf-8")


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    # ログは標準出力へ (CI のログで要求の流れを追えるように)。
    def log_message(self, fmt, *args):
        sys.stdout.write("stub: %s\n" % (fmt % args))
        sys.stdout.flush()

    def _send(self, status, body, content_type):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if body:
            self.wfile.write(body)

    def _send_json(self, status, obj):
        self._send(status, json.dumps(obj).encode("utf-8"), "application/json")

    def _send_file(self, path, content_type):
        try:
            with open(path, "rb") as f:
                body = f.read()
        except OSError:
            self._send_json(404, {"detail": "not found"})
            return
        self._send(200, body, content_type)

    def do_GET(self):
        parsed = urlparse(self.path)
        path = parsed.path
        query = parse_qs(parsed.query)
        parts = [p for p in path.split("/") if p != ""]

        if path == "/api/videos":
            self._send_json(200, {
                "total": len(PROGRAMS),
                "recorded_programs": [PROGRAMS[1], PROGRAMS[2]],
            })
            return
        if path == "/api/videos/storage-status":
            self._send_json(200, STORAGE_STATUS)
            return
        if path == "/api/channels":
            if os.environ.get("STUB_SAMPLE_CHANNELS") == "1":
                self._send_json(200, sample_channels())
            else:
                self._send_json(200, EMPTY_CHANNELS)
            return
        # 撮影用の見本データ (番組表・サーバーの土台・録画予約)。
        # STUB_SAMPLE_CHANNELS=1 のときだけ返し、通常のスモーク
        # テストでは今までどおり 404 にする。
        if os.environ.get("STUB_SAMPLE_CHANNELS") == "1":
            if path == "/api/programs/timetable":
                self._send_json(200, sample_timetable(query))
                return
            if path == "/api/settings/server":
                self._send_json(200, {"general": {"backend": "EDCB"}})
                return
            if path == "/api/recording/reservations":
                self._send_json(200, sample_reservations())
                return
        # /api/channels/{局}/logo (録画一覧のカードが局ロゴを取りに来る)。
        if len(parts) == 4 and parts[0] == "api" and parts[1] == "channels" and parts[3] == "logo":
            self._send_file(os.path.join(MEDIA_DIR, "thumbnail.png"), "image/png")
            return

        # /api/videos/{番号} と、その下の入口。
        if len(parts) >= 3 and parts[0] == "api" and parts[1] == "videos":
            try:
                video_id = int(parts[2])
            except ValueError:
                video_id = None
            program = PROGRAMS.get(video_id)
            if program is not None:
                if len(parts) == 3:
                    self._send_json(200, program)
                    return
                sub = parts[3]
                if sub == "thumbnail":
                    self._send_file(os.path.join(MEDIA_DIR, "thumbnail.png"), "image/png")
                    return
                if sub == "jikkyo":
                    self._send_json(200, {
                        "is_success": True,
                        "comments": COMMENTS,
                        "detail": "",
                    })
                    return
                if sub == "bookmarks":
                    self._send_json(200, [])
                    return

        # /api/streams/live/{局}/{画質}/mpegts (撮影用)。
        # 見本の区切り3つ分をつないで返す (生放送プレイヤーの
        # 撮影用。STUB_SAMPLE_CHANNELS=1 のときだけ)。
        if (len(parts) == 6 and parts[0] == "api" and parts[1] == "streams"
                and parts[2] == "live" and parts[5] == "mpegts"
                and os.environ.get("STUB_SAMPLE_CHANNELS") == "1"):
            body = b""
            for seq in range(3):
                try:
                    with open(os.path.join(MEDIA_DIR, "seg%d.ts" % seq),
                              "rb") as f:
                        body += f.read()
                except OSError:
                    pass
            if body:
                self._send(200, body, "video/MP2T")
                return

        # /api/streams/video/{番号}/{画質}/playlist と /segment。
        if len(parts) == 6 and parts[0] == "api" and parts[1] == "streams" and parts[2] == "video":
            try:
                video_id = int(parts[3])
            except ValueError:
                video_id = None
            if video_id in PROGRAMS:
                kind = parts[5]
                if kind == "playlist":
                    session_id = query.get("session_id", ["smoke"])[0]
                    self._send(200, playlist_body(session_id),
                               "application/vnd.apple.mpegurl")
                    return
                if kind == "segment":
                    try:
                        seq = int(query.get("sequence", ["0"])[0])
                    except ValueError:
                        seq = 0
                    seq = min(max(seq, 0), 2)
                    self._send_file(os.path.join(MEDIA_DIR, "seg%d.ts" % seq),
                                    "video/MP2T")
                    return

        self._send_json(404, {"detail": "not found"})

    def do_PUT(self):
        parsed = urlparse(self.path)
        parts = [p for p in parsed.path.split("/") if p != ""]
        # /api/streams/video/{番号}/{画質}/keep-alive は成功だけ返す。
        if (len(parts) == 6 and parts[0] == "api" and parts[1] == "streams"
                and parts[2] == "video" and parts[5] == "keep-alive"):
            self._send_json(200, {})
            return
        self._send_json(404, {"detail": "not found"})

    def do_POST(self):
        parsed = urlparse(self.path)
        parts = [p for p in parsed.path.split("/") if p != ""]
        # 本体 (再生位置の報告など) は読み捨てて、成功だけ返す。
        length = int(self.headers.get("Content-Length") or 0)
        if length > 0:
            self.rfile.read(length)
        # /api/videos/{番号}/watched は成功だけ返す。
        if (len(parts) == 4 and parts[0] == "api" and parts[1] == "videos"
                and parts[3] == "watched"):
            self._send_json(200, {})
            return
        self._send_json(404, {"detail": "not found"})


def main():
    server = ThreadingHTTPServer(("127.0.0.1", PORT), Handler)
    print("stub server listening on http://127.0.0.1:%d" % PORT, flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
