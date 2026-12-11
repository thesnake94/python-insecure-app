"""Smoke test du runtime durci, sans port publie ni connexion externe."""
import json
import subprocess
import sys


def docker(*args):
    result = subprocess.run(["docker", *args], text=True, capture_output=True)
    if result.returncode:
        raise RuntimeError(result.stderr.strip() or result.stdout.strip())
    return result.stdout.strip()


def main(image):
    probe = '''
import importlib.util,json,os,shutil
tools = {name: shutil.which(name) for name in ('sh','bash','curl','wget','gcc','nc','apt','pip','uv')}
assert os.getuid() == 65532, 'UID inattendu'
assert not any(tools.values()), tools
assert not any(os.path.exists(p) for p in ('/bin/sh','/usr/bin/sh','/bin/bash','/usr/bin/bash'))
assert importlib.util.find_spec('pip') is None
assert importlib.util.find_spec('uv') is None
from app.main import app
print(json.dumps({'uid':os.getuid(),'tools':tools,'application':app.title}))
'''
    print(docker("run", "--rm", "--network", "none", "--entrypoint", "/opt/venv/bin/python3", image, "-c", probe))
    shell = subprocess.run(["docker", "run", "--rm", "--entrypoint", "/bin/sh", image],
                           text=True, capture_output=True)
    if shell.returncode == 0 or "no such file or directory" not in shell.stderr:
        raise RuntimeError("Absence du shell non demontree : " + shell.stderr)
    print("TEST SHELL : rejet confirme (/bin/sh absent)")
    container = docker("run", "-d", "--rm", "--network", "none", "--read-only",
                       "--cap-drop", "ALL", "--security-opt", "no-new-privileges",
                       "--tmpfs", "/tmp:rw,noexec,nosuid,size=16m", image)
    health = '''
import json,time,urllib.request
for attempt in range(60):
    try:
        response = urllib.request.urlopen('http://127.0.0.1:1337/openapi.json',timeout=2)
        data = json.load(response)
        print('HTTP 200 :',data['info']['title'])
        break
    except (OSError,ValueError):
        time.sleep(0.25)
else:
    raise SystemExit('Serveur non disponible apres attente')
'''
    try:
        print(docker("exec", container, "/opt/venv/bin/python3", "-c", health))
    except Exception:
        print(docker("logs", container), file=sys.stderr)
        raise
    finally:
        docker("stop", "--time", "3", container)
    print("Runtime valide : nonroot, sans outils, serveur fonctionnel sans reseau externe.")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage : python scripts/verify_container.py IMAGE")
    main(sys.argv[1])
