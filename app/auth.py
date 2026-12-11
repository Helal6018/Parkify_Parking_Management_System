"""Login/role guard shared by all route modules."""
from functools import wraps

from flask import session, redirect, url_for, flash


def login_required(*roles):
    """Require login, optionally one of the given roles."""
    def deco(view):
        @wraps(view)
        def wrapper(*args, **kwargs):
            if "user_id" not in session:
                flash("Please log in first.", "warning")
                return redirect(url_for("users.login"))
            if roles and session.get("role") not in roles:
                flash("You do not have permission for that page.", "danger")
                return redirect(url_for("dashboard"))
            return view(*args, **kwargs)
        return wrapper
    return deco
