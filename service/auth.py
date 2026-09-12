import base64
import hashlib
import hmac
import json
import os
import time

from fastapi import Header, HTTPException


def require_shared_secret(x_pipeline_secret: str = Header(default="")) -> None:
    """Server-to-server calls from the Next.js editor (poll/cancel/audio) —
    the only caller that ever holds PIPELINE_SHARED_SECRET. It has no other
    access control, since the alternative (allowlisting Fly's outbound IPs)
    isn't reliable. See the Security section of the design spec."""
    expected = os.environ.get("PIPELINE_SHARED_SECRET", "")
    if not expected or not hmac.compare_digest(x_pipeline_secret, expected):
        raise HTTPException(status_code=401, detail="Unauthorized")


def _b64url_decode(data: str) -> bytes:
    return base64.urlsafe_b64decode(data + "=" * (-len(data) % 4))


def verify_upload_token(x_upload_token: str = Header(default="")) -> dict:
    """The browser uploads video directly to this service now, bypassing
    the Next.js relay that was dropping large uploads on Fly's inter-app
    backhaul. The browser can never hold PIPELINE_SHARED_SECRET (it would
    be readable in devtools, letting anyone bypass Next.js's rate
    limiting), so Next.js mints this short-lived, single-purpose,
    HMAC-signed token per upload instead — see
    editor/lib/server/upload-token.ts, which this must stay byte-for-byte
    compatible with (base64url, HMAC-SHA256, same secret)."""
    secret = os.environ.get("PIPELINE_SHARED_SECRET", "")
    body_b64, sep, sig_b64 = x_upload_token.partition(".")
    if not secret or not sep:
        raise HTTPException(status_code=401, detail="Unauthorized")

    expected_sig = (
        base64.urlsafe_b64encode(
            hmac.new(secret.encode(), body_b64.encode(), hashlib.sha256).digest()
        )
        .decode()
        .rstrip("=")
    )
    if not hmac.compare_digest(sig_b64, expected_sig):
        raise HTTPException(status_code=401, detail="Unauthorized")

    try:
        payload = json.loads(_b64url_decode(body_b64))
    except (ValueError, UnicodeDecodeError):
        raise HTTPException(status_code=401, detail="Unauthorized")

    if not isinstance(payload, dict) or payload.get("exp", 0) < time.time() * 1000:
        raise HTTPException(status_code=401, detail="這個上傳授權已經過期，請重新整理頁面再試一次。")

    return payload
