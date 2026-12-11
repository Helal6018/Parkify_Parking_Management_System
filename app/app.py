"""Parkify - Smart Parking Management System (Flask front end).

Run:  python app.py   then open http://127.0.0.1:5000
"""
import os
from pathlib import Path

from dotenv import load_dotenv
from flask import Flask, render_template

load_dotenv(Path(__file__).with_name(".env"))

from db import close_conn, query  # noqa: E402


def create_app():
    app = Flask(__name__)
    app.secret_key = os.getenv("SECRET_KEY", "dev-only-change-me")
    app.teardown_appcontext(close_conn)

    from routes.users import bp as users_bp        # Module 1 - Member 1
    from routes.parking import bp as parking_bp    # Module 2 - Member 2
    from routes.billing import bp as billing_bp    # Module 3 - Member 3
    app.register_blueprint(users_bp)
    app.register_blueprint(parking_bp)
    app.register_blueprint(billing_bp)

    @app.route("/")
    def dashboard():
        lots = query("SELECT * FROM v_lot_occupancy ORDER BY lot_id")
        totals = query("""
            SELECT (SELECT COUNT(*) FROM parking_session WHERE exit_time IS NULL) AS parked,
                   (SELECT COUNT(*) FROM reservation WHERE status = 'confirmed'
                                                     AND end_time > now())     AS upcoming,
                   (SELECT COALESCE(SUM(amount), 0) FROM payment
                     WHERE status = 'paid' AND paid_at >= date_trunc('day', now())) AS today_revenue,
                   (SELECT COUNT(*) FROM payment WHERE status = 'pending')     AS pending
        """, one=True)
        return render_template("dashboard.html", lots=lots, totals=totals)

    return app


app = create_app()

if __name__ == "__main__":
    app.run(debug=True)
