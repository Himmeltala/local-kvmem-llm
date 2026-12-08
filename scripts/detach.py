import subprocess, sys, os
log, pidfile = sys.argv[1], sys.argv[2]
cmd = sys.argv[3:]
flags = 0x00000008 | 0x00000200  # DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP
f = open(log, "ab", buffering=0)
p = subprocess.Popen(cmd, stdout=f, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL,
                     creationflags=flags, cwd=os.getcwd())
open(pidfile, "w").write(str(p.pid))
print(p.pid)
