"""MODULE 2 - Lots, Slots, Sensors, Reservations, Check-in (Member 2)."""
from datetime import datetime, timedelta

from flask import Blueprint, render_template, request, redirect, url_for, flash, session

from auth import login_required
from db import query, execute, DbError

bp = Blueprint("parking", __name__)


@bp.route("/lots")
def lots():
    rows = query("""SELECT o.*, l.address, l.open_time, l.close_time
                    FROM v_lot_occupancy o JOIN parking_lot l USING (lot_id)
                    ORDER BY lot_id""")
    return render_template("lots.html", lots=rows)


@bp.route("/lots/<int:lot_id>")
def lot_detail(lot_id):
    lot = query("SELECT * FROM parking_lot WHERE lot_id = %s", (lot_id,), one=True)
    slots = query("""
        SELECT s.*, vt.type_name, v.plate_no,
               EXISTS (SELECT 1 FROM reservation r
                       WHERE r.slot_id = s.slot_id AND r.status = 'confirmed'
                         AND r.end_time > now()) AS has_booking
        FROM parking_slot s
        JOIN vehicle_type vt USING (type_id)
        LEFT JOIN parking_session ps ON ps.slot_id = s.slot_id AND ps.exit_time IS NULL
        LEFT JOIN vehicle v ON v.vehicle_id = ps.vehicle_id
        WHERE s.lot_id = %s ORDER BY s.floor_no, s.slot_code""", (lot_id,))
    tariffs = query("""SELECT t.*, vt.type_name FROM tariff t JOIN vehicle_type vt USING (type_id)
                       WHERE lot_id = %s ORDER BY vt.size_rank""", (lot_id,))
    floors = sorted({s["floor_no"] for s in slots})
    return render_template("lot_detail.html", lot=lot, slots=slots, floors=floors, tariffs=tariffs)


@bp.route("/reserve", methods=["GET", "POST"])
@login_required()
def reserve():
    uid = session["user_id"]
    vehicles = query("""SELECT v.vehicle_id, v.plate_no, v.type_id, vt.type_name
                        FROM vehicle v JOIN vehicle_type vt USING (type_id)
                        WHERE owner_id = %s""", (uid,))
    lots = query("SELECT lot_id, name, city FROM parking_lot ORDER BY lot_id")

    if request.method == "POST" and "slot_id" in request.form:      # book it
        f = request.form
        try:
            row = execute("""INSERT INTO reservation(user_id, vehicle_id, slot_id, start_time, end_time)
                             VALUES (%s, %s, %s, %s, %s) RETURNING reservation_id""",
                          (uid, f["vehicle_id"], f["slot_id"], f["start"], f["end"]), fetch_one=True)
            flash(f"Reservation #{row['reservation_id']} confirmed.", "success")
            return redirect(url_for("parking.my_reservations"))
        except DbError as e:
            flash(f"Booking failed: {e}", "danger")

    # search
    now = datetime.now().replace(second=0, microsecond=0) + timedelta(hours=1)
    form = {
        "lot_id": request.values.get("lot_id", lots[0]["lot_id"] if lots else ""),
        "vehicle_id": request.values.get("vehicle_id", vehicles[0]["vehicle_id"] if vehicles else ""),
        "start": request.values.get("start", now.strftime("%Y-%m-%dT%H:%M")),
        "end": request.values.get("end", (now + timedelta(hours=2)).strftime("%Y-%m-%dT%H:%M")),
    }
    results = None
    if request.values.get("search") and vehicles:
        vtype = next((v["type_id"] for v in vehicles if str(v["vehicle_id"]) == str(form["vehicle_id"])), None)
        results = query("SELECT * FROM find_available_slots(%s, %s::smallint, %s, %s)",
                        (form["lot_id"], vtype, form["start"], form["end"]))
    return render_template("reserve.html", vehicles=vehicles, lots=lots, form=form, results=results)


@bp.route("/reservations")
@login_required()
def my_reservations():
    if session["role"] in ("admin", "operator"):
        where, params = "", ()
    else:
        where, params = "WHERE r.user_id = %s", (session["user_id"],)
    rows = query(f"""SELECT r.*, u.full_name, v.plate_no, s.slot_code, l.name AS lot
                     FROM reservation r
                     JOIN app_user u USING (user_id)
                     JOIN vehicle v USING (vehicle_id)
                     JOIN parking_slot s USING (slot_id)
                     JOIN parking_lot l ON l.lot_id = s.lot_id
                     {where} ORDER BY r.start_time DESC""", params)
    return render_template("reservations.html", reservations=rows)


@bp.route("/reservations/<int:rid>/cancel", methods=["POST"])
@login_required()
def cancel_reservation(rid):
    try:
        execute("""UPDATE reservation SET status = 'cancelled'
                   WHERE reservation_id = %s AND status = 'confirmed'
                     AND (user_id = %s OR %s IN ('admin', 'operator'))""",
                (rid, session["user_id"], session["role"]))
        flash("Reservation cancelled.", "success")
    except DbError as e:
        flash(str(e), "danger")
    return redirect(url_for("parking.my_reservations"))


@bp.route("/gate", methods=["GET", "POST"])
@login_required("admin", "operator")
def gate():
    """Entry/exit gate: operator checks vehicles in (here) and out (billing module)."""
    if request.method == "POST":
        try:
            row = execute("CALL check_in(%s, %s, NULL)",
                          (request.form["plate_no"], request.form["slot_id"]), fetch_one=True)
            flash(f"Checked in. Session #{row['p_session_id']} started.", "success")
        except DbError as e:
            flash(f"Check-in failed: {e}", "danger")
        return redirect(url_for("parking.gate"))

    free = query("""SELECT s.slot_id, s.slot_code, l.name AS lot, vt.type_name
                    FROM parking_slot s JOIN parking_lot l USING (lot_id)
                    JOIN vehicle_type vt USING (type_id)
                    WHERE s.status = 'available' ORDER BY l.lot_id, s.slot_code""")
    active = query("SELECT * FROM v_active_sessions ORDER BY entry_time")
    return render_template("gate.html", free=free, active=active)


@bp.route("/sensor", methods=["POST"])
@login_required("admin", "operator")
def sensor_event():
    """Simulate an IoT sensor reading for a slot."""
    try:
        execute("""INSERT INTO sensor_event(sensor_id, is_occupied)
                   SELECT sensor_id, %s FROM sensor WHERE slot_id = %s""",
                (request.form["occupied"] == "1", request.form["slot_id"]))
        flash("Sensor reading recorded.", "info")
    except DbError as e:
        flash(str(e), "danger")
    return redirect(request.referrer or url_for("parking.lots"))
