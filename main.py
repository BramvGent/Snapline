"""Craft Anything entry point for the native Swift application."""
import os
from pathlib import Path
import subprocess
import sys
root = Path(__file__).resolve().parent
binary = root / '.build/debug/Snapline'
env = os.environ.copy()
env['CLANG_MODULE_CACHE_PATH'] = str(root / '.cache/clang')
env['SWIFTPM_MODULECACHE_OVERRIDE'] = str(root / '.cache/swift')
# SwiftPM incrementally rebuilds changed sources before every launch.
subprocess.run(['swift', 'build', '--package-path', str(root), '--disable-sandbox'], env=env, check=True)
os.execv(str(binary), [str(binary), *sys.argv[1:]])
