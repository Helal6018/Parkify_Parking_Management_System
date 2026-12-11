"""MODULE 3 - Check-out, Payments, Reports (Member 3)."""
from flask import Blueprint, render_template, request, redirect, url_for, flash, session

from auth import login_required
from db import query, execute, DbError

bp = Blueprint("billing", __name__)


@bp.route("/checkout", methods=["POST"])
@login_required("admin", "operator")
def checkout():
    try:
        row = execute("CALL check_out(%s, NULL, NULL)", (request.form["plate_no"],), fetch_one=True)
        flash(f"Checked out. Session #{row['p_session_id']} - amount due {row['p_amount']}.", "success")
    except DbError as e:
        flash(f"Check-out failed: {e}", "danger")
    return redirect(url_for("parking.gate"))


@bp.route("/payments")
@login_required()
def payments():
    staff = session["role"] in ("admin", "operator")
    where = "" if staff else "WHERE v.owner_id = %s"
    params = () if staff else (session["user_id"],)
    rows = query(f"""SELECT p.*, v.plate_no, u.full_name, l.name AS lot, ps.entry_time, ps.exit_time
                     FROM payment p
                     JOIN parking_session ps USING (session_id)
                     JOIN vehicle v ON v.vehicle_id = ps.vehicle_id
                     JOIN app_user u ON u.user_id = v.owner_id
                     JOIN parking_slot s ON s.slot_id = ps.slot_id
                     JOIN parking_lot l ON l.lot_id = s.lot_id
                     {where}
                     ORDER BY (p.status = 'pending') DESC, p.created_at DESC
                     LIMIT 100""", params)
    return render_template("payments.html", payments=rows)


@bp.route("/payments/<int:pid>/pay", methods=["POST"])
@login_required()
def pay(pid):
    try:
        execute("CALL pay_bill(%s, %s)", (pid, request.form["method"]))
        flash(f"Payment #{pid} received.", "success")
    except DbError as e:
        flash(f"Payment failed: {e}", "danger")
    return redirect(url_for("billing.payments"))


@bp.route("/reports")
@login_required("admin", "operator")
def reports():
    execute("REFRESH MATERIALIZED VIEW CONCURRENTLY mv_daily_revenue")
    revenue = query("""SELECT * FROM mv_daily_revenue
                       WHERE day >= CURRENT_DATE - 14 ORDER BY day DESC, lot""")
    by_lot = query("""SELECT lot, SUM(revenue) AS revenue, SUM(payments) AS payments
                      FROM mv_daily_revenue GROUP BY lot ORDER BY revenue DESC""")
    peak = query("SELECT * FROM v_peak_hours ORDER BY hour_of_day")
    top_users = query("""
        SELECT full_name, COUNT(*) AS visits, SUM(amount) AS spent,
               RANK() OVER (ORDER BY SUM(amount) DESC NULLS LAST) AS rnk
        FROM v_user_history GROUP BY user_id, full_name
        ORDER BY spent DESC NULLS LAST LIMIT 5""")
    avg_stay = query("""
        SELECT vt.type_name,
               ROUND(AVG(EXTRACT(EPOCH FROM (exit_time - entry_time)) / 3600)::numeric, 2) AS avg_hours,
               COUNT(*) AS sessions
        FROM parking_session ps JOIN vehicle v USING (vehicle_id)
        JOIN vehicle_type vt USING (type_id)
        WHERE exit_time IS NOT NULL GROUP BY vt.type_name, vt.size_rank ORDER BY vt.size_rank""")
    audit = query("""SELECT l.changed_at, s.slot_code, pl.name AS lot, l.old_status, l.new_status
                     FROM slot_status_log l JOIN parking_slot s USING (slot_id)
                     JOIN parking_lot pl ON pl.lot_id = s.lot_id
                     WHERE l.old_status IS NOT NULL
                     ORDER BY l.log_id DESC LIMIT 15""")
    max_entries = max((p["entries"] for p in peak), default=1)
    return render_template("reports.html", revenue=revenue, by_lot=by_lot, peak=peak,
                           max_entries=max_entries, top_users=top_users, avg_stay=avg_stay, audit=audit)
