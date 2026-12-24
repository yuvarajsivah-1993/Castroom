"""Smoke test the shipped Mac executable against a local stand-in receiver."""
import http.client, json, os, pathlib, socket, subprocess, tempfile, time
from concurrent.futures import ThreadPoolExecutor
root=pathlib.Path(__file__).resolve().parents[1]
exe=os.environ.get('SENDER',str(root/'dist/Castroom.app/Contents/MacOS/Castroom'))
def launch(*args):
    return subprocess.Popen([exe,'127.0.0.1',*map(str,args)],stdout=subprocess.PIPE,text=True)
with tempfile.TemporaryDirectory() as tmp, socket.socket() as tv:
    tv.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1)
    tv.settimeout(10)
    tv.bind(('127.0.0.1',49716))
    tv.listen()
    movie=pathlib.Path(tmp)/'சோதனை film.mp4'
    pic=root/'assets/Castroom.png'
    movie.touch()
    assert launch('123456',3,movie).wait(timeout=10)==1
    assert launch('123456',3,tmp).wait(timeout=10)==1
    assert launch('bad',3,pic).wait(timeout=10)==1
    payload=os.urandom(1200000)
    movie.write_bytes(payload)
    for accepted in [False,True,True]:
        p=launch('123456',3,movie,pic)
        try:
            with tv.accept()[0] as client:
                client.settimeout(6)
                req=client.recv(2048).decode().split()
                assert req[:2]==['CAST2','123456']
                port=int(req[2])
                key=req[3]
                if not accepted:
                    client.sendall(b'0')
                    assert p.wait(timeout=4)==1
                    continue
                client.sendall(b'1')
                def get(path='0',r=None,method='GET',token=key):
                    c=http.client.HTTPConnection('127.0.0.1',port,timeout=4)
                    c.request(method,'/'+token+'/'+path,headers={} if r is None else {'Range':'bytes='+r})
                    res=c.getresponse()
                    data=res.read()
                    c.close()
                    return res.status,data
                assert get(token='wrong')[0]==404
                assert get('../etc/passwd')[0]==404
                assert get('2')[0]==404
                assert get(method='POST')[0]==404
                assert get(method='HEAD')==(200,b'')
                assert json.loads(get('list')[1])[0]['name']==movie.name
                assert get()==(200,payload)
                for bounds,expected in [('0-0',payload[:1]),('20-30',payload[20:31]),('-16',payload[-16:]),('900000-',payload[900000:]),('0-9999999999',payload)]:
                    assert get(r=bounds)==(206,expected),bounds
                for bounds in ['-0','-','1200000-','9-8','1-abc','1-2,5-6','18446744073709551616-']:
                    assert get(r=bounds)[0] in (400,416),bounds
                with ThreadPoolExecutor(4) as pool:
                    assert all(d==(206,payload[4:20]) for d in pool.map(lambda _:get(r='4-19'),range(32)))
                t=time.monotonic()
                img=get('1')[1]
                cold=time.monotonic()-t
                assert img.startswith(b'\xff\xd8')
                t=time.monotonic()
                for i in range(4):assert get('1')[1]==img
                print('JPEG first and cached average ms',round(1000*cold,1),round((time.monotonic()-t)*250,1))
                movie.unlink()
                assert get()[0]==500
                movie.write_bytes(payload)
            assert p.wait(timeout=5)==0
            with socket.socket() as check:
                assert check.connect_ex(('127.0.0.1',port))!=0
        finally:
            if p.poll() is None:p.terminate()
print('PASS pairing, inputs, manifest, image cache, ranges, concurrent reads, disconnect and reconnect')
