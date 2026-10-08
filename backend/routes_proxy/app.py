"""WALK/DRIVE proxy with the existing App Check and ADC boundary."""

import json
import math
from threading import Lock

import firebase_admin
from firebase_admin import app_check
from flask import Flask, jsonify, request
from google.api_core import exceptions as google_errors
from google.auth.exceptions import GoogleAuthError
from google.maps import routing_v2
from werkzeug.exceptions import HTTPException


FIELD_MASK = (
    "routes.distanceMeters,routes.duration,routes.polyline.encodedPolyline"
)
UPSTREAM_TIMEOUT_SECONDS = 15
_firebase_lock = Lock()


def _verify_app_check(token):
    # Reuse the process-wide default app; health checks never initialize ADC.
    with _firebase_lock:
        try:
            firebase_app = firebase_admin.get_app()
        except ValueError:
            firebase_app = firebase_admin.initialize_app()
    # TODO: Consider replay protection later for especially sensitive endpoints.
    app_check.verify_token(token, app=firebase_app)


def _unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError("Duplicate JSON key")
        result[key] = value
    return result


def _reject_constant(_value):
    raise ValueError("Non-finite JSON number")


def _coordinate(value, limit):
    # Compare before isfinite: huge JSON integers must not overflow float conversion.
    if type(value) not in (int, float) or not -limit <= value <= limit:
        raise ValueError("Invalid coordinate")
    if not math.isfinite(value):
        raise ValueError("Invalid coordinate")
    return value


def _waypoint(value):
    if not isinstance(value, dict) or set(value) != {"latitude", "longitude"}:
        raise ValueError("Invalid waypoint")
    return {
        "location": {
            "lat_lng": {
                "latitude": _coordinate(value["latitude"], 90),
                "longitude": _coordinate(value["longitude"], 180),
            }
        }
    }


def create_app(routes_client_factory=None, app_check_verifier=None):
    """Inject client/verifier for offline tests; defaults use ADC lazily."""
    app = Flask(__name__)
    app.config.update(MAX_CONTENT_LENGTH=16 * 1024)
    factory = routes_client_factory or routing_v2.RoutesClient
    verify_app_check = app_check_verifier or _verify_app_check
    client = None
    client_lock = Lock()

    def get_client():
        nonlocal client
        with client_lock:
            if client is None:
                # Cloud Run will supply its service identity through ADC.
                # No credentials or keys are loaded explicitly by this service.
                client = factory()
            return client

    def error(category, status):
        return jsonify(error=category), status

    @app.errorhandler(Exception)
    def sanitized_error(exception):
        # Do not log exception strings, request bodies or Google metadata.
        if isinstance(exception, HTTPException):
            if exception.code == 404:
                return error("NOT_FOUND", 404)
            if exception.code == 405:
                return error("METHOD_NOT_ALLOWED", 405)
            return error("INVALID_ARGUMENT", 400)
        return error("INTERNAL_ERROR", 500)

    @app.get("/health")
    def health():
        # Liveness only: no ADC discovery, client initialization or network call.
        return jsonify(status="ok")

    @app.post("/v1/routes/walk")
    def walk():
        return compute_route(routing_v2.RouteTravelMode.WALK)

    @app.post("/v1/routes/drive")
    def drive():
        return compute_route(routing_v2.RouteTravelMode.DRIVE)

    def compute_route(travel_mode):
        token = request.headers.get("X-Firebase-AppCheck", "").strip()
        if not token:
            return error("APP_CHECK_REQUIRED", 401)
        try:
            verify_app_check(token)
        except Exception:
            # Fail closed without exposing tokens, claims or verifier details.
            return error("APP_CHECK_INVALID", 401)

        try:
            if not request.is_json:
                return error("INVALID_ARGUMENT", 400)
            body = json.loads(
                request.get_data(),
                parse_constant=_reject_constant,
                object_pairs_hook=_unique_object,
            )
            if not isinstance(body, dict) or set(body) != {"origin", "destination"}:
                return error("INVALID_ARGUMENT", 400)
            route_request = routing_v2.ComputeRoutesRequest(
                origin=_waypoint(body["origin"]),
                destination=_waypoint(body["destination"]),
                travel_mode=travel_mode,
                compute_alternative_routes=False,
            )
        except (ValueError, TypeError, RecursionError):
            return error("INVALID_ARGUMENT", 400)

        try:
            response = get_client().compute_routes(
                request=route_request,
                metadata=(("x-goog-fieldmask", FIELD_MASK),),
                retry=None,
                timeout=UPSTREAM_TIMEOUT_SECONDS,
            )
            if not response.routes:
                return error("NO_ROUTE", 404)
            route = response.routes[0]
            # The proto-plus convenience value is a timedelta and loses nanoseconds.
            # Read the public protobuf representation for canonical duration JSON.
            duration = routing_v2.Route.pb(route).duration
            if (
                route.distance_meters < 0
                or duration.seconds < 0
                or duration.nanos < 0
                or not route.polyline.encoded_polyline.strip()
            ):
                return error("ROUTES_UPSTREAM_ERROR", 502)
            return jsonify(
                distanceMeters=route.distance_meters,
                duration=duration.ToJsonString(),
                encodedPolyline=route.polyline.encoded_polyline,
            )
        except google_errors.InvalidArgument:
            return error("INVALID_ARGUMENT", 400)
        except (google_errors.ResourceExhausted, google_errors.TooManyRequests):
            return error("RESOURCE_EXHAUSTED", 429)
        except (
            google_errors.ServiceUnavailable,
            google_errors.DeadlineExceeded,
            GoogleAuthError,
        ):
            return error("ROUTES_UNAVAILABLE", 503)
        except Exception:
            return error("ROUTES_UPSTREAM_ERROR", 502)

    return app


app = create_app()
