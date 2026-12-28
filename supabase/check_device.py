"""Check the registered device through the hosted function without writing data."""
import getpass
import re
import urllib.error
import urllib.request

project = input("Project ref (the part before .supabase.co): ").strip()
if not re.fullmatch(r"[a-z0-9]+", project):
    raise SystemExit("Expected a project reference, not a URL.")
token = getpass.getpass("Private ESP32 token: ").strip()
if not re.fullmatch(r"[a-f0-9]{64}", token):
    raise SystemExit("Expected the 64-character device token.")
request = urllib.request.Request(
    f"https://{project}.supabase.co/functions/v1/upload-measurements",
    data=b'{"check":true}',
    headers={"Content-Type": "application/json"},
)
request.add_unredirected_header("Authorization", "Bearer " + token)
try:
    with urllib.request.urlopen(request, timeout=20) as response:
        print(response.status, response.read().decode())
except urllib.error.HTTPError as error:
    raise SystemExit(f"{error.code} {error.read().decode()}")
