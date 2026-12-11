"""MODULE 1 - Users & Vehicles (Member 1)."""
from flask import Blueprint, render_template, request, redirect, url_for, flash, session

from auth import login_required
from db import query, execute, DbError

bp = Blueprint("users", __name__)


@bp.route("/login", methods=["GET", "POST"])
def login():
    if request.method == "POST":
        row = query("SELECT check_login(%s, %s) AS uid",
                    (request.form["email"], request.form["password"]), one=True)
        if row and row["uid"]:
            user = query("SELECT user_id, full_name, role FROM app_user WHERE user_id = %s",
                         (row["uid"],), one=True)
            session.update(user_id=user["user_id"], name=user["full_name"], role=user["role"])
            flash(f"Welcome, {user['full_name']}!", "success")
            return redirect(url_for("dashboard"))
        flash("Wrong email or password.", "danger")
    return render_template("login.html")


@bp.route("/logout")
def logout():
    session.clear()
    return redirect(url_for("users.login"))


@bp.route("/register", methods=["GET", "POST"])
def register():
    if request.method == "POST":
        f = request.form
        try:
            execute("SELECT register_user(%s, %s, %s, %s)",
                    (f["full_name"], f["email"], f["phone"] or None, f["password"]))
            flash("Account created. Please log in.", "success")
            return redirect(url_for("users.login"))
        except DbError as e:
            flash(f"Could not register: {e}", "danger")
    return render_template("register.html")


@bp.route("/vehicles", methods=["GET", "POST"])
@login_required()
def vehicles():
    uid = session["user_id"]
    if request.method == "POST":
        f = request.form
        try:
            execute("""INSERT INTO vehicle(owner_id, type_id, plate_no, make, model, color, is_electric)
                       VALUES (%s, %s, upper(%s), %s, %s, %s, %s)""",
                    (uid, f["type_id"], f["plate_no"].strip(), f["make"], f["model"],
                     f["color"], "is_electric" in f))
            flash("Vehicle added.", "success")
        except DbError as e:
            flash(f"Could not add vehicle: {e}", "danger")
        return redirect(url_for("users.vehicles"))

    rows = query("""SELECT v.*, vt.type_name,
                           (SELECT COUNT(*) FROM parking_session ps WHERE ps.vehicle_id = v.vehicle_id) AS visits
                    FROM vehicle v JOIN vehicle_type vt USING (type_id)
                    WHERE v.owner_id = %s ORDER BY v.vehicle_id""", (uid,))
    types = query("SELECT * FROM vehicle_type ORDER BY size_rank")
    history = query("""SELECT * FROM v_user_history WHERE user_id = %s
                       ORDER BY entry_time DESC LIMIT 15""", (uid,))
    return render_template("vehicles.html", vehicles=rows, types=types, history=history)


@bp.route("/vehicles/<int:vid>/delete", methods=["POST"])
@login_required()
def delete_vehicle(vid):
    try:
        execute("DELETE FROM vehicle WHERE vehicle_id = %s AND owner_id = %s", (vid, session["user_id"]))
        flash("Vehicle removed.", "success")
    except DbError as e:
        flash(f"Cannot remove vehicle: {e}", "danger")
    return redirect(url_for("users.vehicles"))


@bp.route("/users")
@login_required("admin")
def user_list():
    rows = query("""SELECT u.user_id, u.full_name, u.email, u.phone, u.role, u.is_active, u.created_at,
                           COUNT(v.vehicle_id) AS vehicles
                    FROM app_user u LEFT JOIN vehicle v ON v.owner_id = u.user_id
                    GROUP BY u.user_id ORDER BY u.user_id""")
    return render_template("users.html", users=rows)
