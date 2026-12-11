"""Smoke test: logs in as each role, opens every page, runs a full parking flow.
Run:  python smoke_test.py      (re-run database/run_all.sql afterwards for clean data)
"""
import re
from datetime import datetime, timedelta

from app import app

client = app.test_client()
fails = 0


def check(label, resp, expect=200, contains=None):
    global fails
    body = resp.get_data(as_text=True)
    ok = resp.status_code == expect and (contains is None or contains in body)
    if not ok:
        fails += 1
        flash = re.findall(r'class="flash [a-z]+">([^<]+)', body)
        print(f"FAIL {label}: HTTP {resp.status_code} {flash}")
    else:
        print(f"ok   {label}")
    return body


def login(email):
    client.get("/logout")
    return client.post("/login", data={"email": email, "password": "parkify123"}, follow_redirects=True)


check("dashboard (anonymous)", client.get("/"), contains="Live dashboard")
check("lots", client.get("/lots"), contains="City Centre Plaza")
check("lot detail", client.get("/lots/1"), contains="F0-01")
check("register", client.post("/register", data={"full_name": "Test Person", "email": "test.person@example.com",
                                                  "phone": "", "password": "parkify123"}, follow_redirects=True),
      contains="Account created")

# driver flow
check("driver login", login("test.person@example.com"), contains="Welcome")
check("add vehicle", client.post("/vehicles", data={"plate_no": "tst-1234", "type_id": "2", "make": "Kia",
                                                     "model": "Rio", "color": "Red"}, follow_redirects=True),
      contains="TST-1234")
body = check("vehicles page", client.get("/vehicles"))
vid = re.search(r'/vehicles/(\d+)/delete', body).group(1)
start = (datetime.now() + timedelta(minutes=10)).strftime("%Y-%m-%dT%H:%M")
end = (datetime.now() + timedelta(hours=2)).strftime("%Y-%m-%dT%H:%M")
body = check("search slots", client.get(f"/reserve?search=1&lot_id=2&vehicle_id={vid}&start={start}&end={end}"),
             contains="slot(s) available")
slot = re.search(r'name="slot_id" value="(\d+)"', body).group(1)
check("book slot", client.post("/reserve", data={"slot_id": slot, "vehicle_id": vid, "start": start, "end": end},
                               follow_redirects=True), contains="confirmed")
check("double book blocked", client.post("/reserve", data={"slot_id": slot, "vehicle_id": vid, "start": start,
                                                           "end": end}, follow_redirects=True),
      contains="Booking failed")
check("driver blocked from gate", client.get("/gate", follow_redirects=True), contains="permission")

# operator flow
check("operator login", login("operator@parkify.local"), contains="Welcome")
check("gate page", client.get("/gate"), contains="Currently parked")
check("check in with reservation", client.post("/gate", data={"plate_no": "TST-1234", "slot_id": slot},
                                               follow_redirects=True), contains="Checked in")
check("check out", client.post("/checkout", data={"plate_no": "TST-1234"}, follow_redirects=True),
      contains="amount due")
body = check("payments page", client.get("/payments"), contains="pending")
pid = re.search(r'/payments/(\d+)/pay', body).group(1)
check("pay bill", client.post(f"/payments/{pid}/pay", data={"method": "card"}, follow_redirects=True),
      contains="received")
check("sensor simulation", client.post("/sensor", data={"slot_id": "2", "occupied": "1"},
                                       follow_redirects=True), contains="Sensor reading")
check("reports", client.get("/reports"), contains="Peak hours")
check("reservations (staff)", client.get("/reservations"), contains="Reservations")

# admin
check("admin login", login("admin@parkify.local"), contains="Welcome")
check("users page", client.get("/users"), contains="Test Person")

print("\nALL PASSED" if fails == 0 else f"\n{fails} FAILED")
