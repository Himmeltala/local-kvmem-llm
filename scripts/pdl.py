"""Parallel HTTP range downloader with resume and optional sha256 check."""
import sys, os, json, hashlib, time, threading, urllib.request, urllib.error

PROXY = os.environ.get("PDL_PROXY", "http://127.0.0.1:10808")

def opener():
    return urllib.request.build_opener(urllib.request.ProxyHandler({"http": PROXY, "https": PROXY}))

def head_size(url):
    req = urllib.request.Request(url, method="GET", headers={"Range": "bytes=0-0", "User-Agent": "curl/8"})
    with opener().open(req, timeout=60) as r:
        cr = r.headers.get("Content-Range", "")
    return int(cr.split("/")[-1])

def main():
    url, out = sys.argv[1], sys.argv[2]
    conns = int(sys.argv[3]) if len(sys.argv) > 3 else 8
    want_sha = sys.argv[4].lower() if len(sys.argv) > 4 else ""
    total = head_size(url)
    part = out + ".part"
    have = os.path.getsize(part) if os.path.exists(part) else 0
    if have > total:
        have = 0
        open(part, "wb").close()
    if have == total:
        print("already complete", total, flush=True)
    else:
        if have == 0:
            open(part, "wb").close()
        print("total=%d have=%d conns=%d" % (total, have, conns), flush=True)
        lock = threading.Lock()
        done = [have]
        CHUNK = 8 * 1024 * 1024
        remaining = total - have
        per = max(CHUNK, (remaining + conns - 1) // conns)
        bounds = []
        start = have
        while start < total:
            bounds.append((start, min(start + per - 1, total - 1)))
            start += per
        stop = [False]

        def worker(b0, b1):
            pos = b0
            while pos <= b1 and not stop[0]:
                end = min(pos + CHUNK - 1, b1)
                for attempt in range(6):
                    try:
                        req = urllib.request.Request(url, headers={"Range": "bytes=%d-%d" % (pos, end), "User-Agent": "curl/8"})
                        with opener().open(req, timeout=120) as r:
                            data = r.read()
                        if len(data) != end - pos + 1:
                            raise IOError("short read %d" % len(data))
                        with open(part, "r+b") as f:
                            f.seek(pos)
                            f.write(data)
                        with lock:
                            done[0] += len(data)
                        break
                    except Exception as e:
                        if attempt == 5:
                            print("FAIL", pos, e, flush=True)
                            stop[0] = True
                            return
                        time.sleep(2 + attempt * 2)
                pos = end + 1

        threads = [threading.Thread(target=worker, args=(a, b), daemon=True) for a, b in bounds]
        for t in threads:
            t.start()
        t0 = time.time()
        while any(t.is_alive() for t in threads):
            time.sleep(10)
            el = time.time() - t0
            with lock:
                d = done[0]
            print("progress %d/%d (%.1f%%) %.2f MB/s" % (d, total, 100.0 * d / total, (d - have) / el / 1e6 if el > 0 else 0), flush=True)
        if stop[0]:
            sys.exit(2)
    size = os.path.getsize(part)
    if size != total:
        print("size mismatch", size, total, flush=True)
        sys.exit(3)
    if want_sha:
        h = hashlib.sha256()
        with open(part, "rb") as f:
            for blk in iter(lambda: f.read(8 << 20), b""):
                h.update(blk)
        got = h.hexdigest()
        print("sha256", got, flush=True)
        if got != want_sha:
            print("SHA MISMATCH expected", want_sha, flush=True)
            sys.exit(4)
    if os.path.exists(out):
        os.remove(out)
    os.rename(part, out)
    print("DONE", out, size, flush=True)

main()
