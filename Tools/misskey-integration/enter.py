import ctypes, os, sys
root, cwd, uid, gid, cmd, *args = sys.argv[1:]
if uid != '0':
    libc = ctypes.CDLL(None, use_errno=True)
    if libc.unshare(0x10000000) != 0:
        raise OSError(ctypes.get_errno(), 'unshare child user namespace')
    with open('/proc/self/uid_map', 'w') as f: f.write(f'{uid} 0 1\n')
    with open('/proc/self/setgroups', 'w') as f: f.write('deny\n')
    with open('/proc/self/gid_map', 'w') as f: f.write(f'{gid} 0 1\n')
os.chroot(root)
os.chdir(cwd)
env = {'PATH':'/usr/local/bin:/usr/bin:/bin', 'HOME':'/tmp', 'LANG':'C.UTF-8'}
for var in ('NODE_ENV','PGPASSWORD'):
    if var in os.environ:
        env[var] = os.environ[var]
os.execve(cmd, [cmd, *args], env)
