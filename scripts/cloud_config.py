"""Inject only the local Supabase host into the device build."""
import json
import re
from pathlib import Path

Import("env")
config = Path(env["PROJECT_DIR"]) / "local" / "cloud.json"
if config.exists():
    url = json.loads(config.read_text()).get("SUPABASE_URL", "")
    if url:
        if not re.fullmatch(r"https://[a-z0-9]+\.supabase\.co", url):
            raise ValueError("Expected https://<project-ref>.supabase.co in local/cloud.json")
        env.Append(CPPDEFINES=[("METEO_URL", env.StringifyMacro(url))])
