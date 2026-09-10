import hmac
import os

from fastapi import Header, HTTPException


def require_shared_secret(x_pipeline_secret: str = Header(default="")) -> None:
    """Only the Next.js editor should ever be able to reach this service —
    it has no other access control, since the alternative (allowlisting
    Vercel's outbound IPs) isn't reliable on a normal Vercel plan. See the
    Security section of the design spec."""
    expected = os.environ.get("PIPELINE_SHARED_SECRET", "")
    if not expected or not hmac.compare_digest(x_pipeline_secret, expected):
        raise HTTPException(status_code=401, detail="Unauthorized")
