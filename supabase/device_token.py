"""Run locally once per device. No network or file access needed."""
import hashlib
import secrets
import uuid

device = uuid.UUID(input("Registered device UUID (devices.id): ").strip())
token = secrets.token_hex(32)
digest = hashlib.sha256(token.encode("ascii")).hexdigest()
print("Edge Function secret name:", "METEO_" + digest)
print("Edge Function secret value:", device)
print("Private ESP32 token (save securely):", token)
