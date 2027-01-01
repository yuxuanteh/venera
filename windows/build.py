import subprocess
import os
import httpx

file = open('pubspec.yaml', 'r')
content = file.read()
file.close()

# Stop here if the Flutter build fails, instead of packaging an old build.
subprocess.run(["flutter", "build", "windows"], shell=True, check=True)

if os.path.exists("build/app-windows.zip"):
    os.remove("build/app-windows.zip")

version = str.split(str.split(content, 'version: ')[1], '+')[0]

subprocess.run(["tar", "-a", "-c", "-f", f"build/windows/Venera-{version}-windows.zip", "-C", "build/windows/x64/runner/Release", "*"]
               , shell=True, check=True)

file = open('windows/build.iss', 'r')
issContent = file.read()
file.close()
newContent = issContent
newContent = newContent.replace("{{version}}", version)
newContent = newContent.replace("{{root_path}}", os.getcwd())

if not os.path.exists("windows/ChineseSimplified.isl"):
    # Pinned to one commit instead of "@latest", so the installer build
    # does not change when that repository changes.
    url = "https://cdn.jsdelivr.net/gh/kira-96/Inno-Setup-Chinese-Simplified-Translation@1ff90acc4ed4aee82b1cda43253243deee3daed4/ChineseSimplified.isl"
    response = httpx.get(url, timeout=60, follow_redirects=True)
    response.raise_for_status()
    with open('windows/ChineseSimplified.isl', 'wb') as file:
        file.write(response.content)

# build.iss is edited in place for the installer build; always put the
# template back, even if the installer build fails.
try:
    with open('windows/build.iss', 'w') as file:
        file.write(newContent)
    subprocess.run(["iscc", "windows/build.iss"], shell=True, check=True)
finally:
    with open('windows/build.iss', 'w') as file:
        file.write(issContent)
