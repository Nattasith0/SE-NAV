"""Offline contract tests: real protobufs, mocked routing client, no ADC/network."""

import copy
import json
import unittest
from unittest.mock import Mock, patch

from google.api_core import exceptions as google_errors
from google.auth.exceptions import DefaultCredentialsError
from google.maps import routing_v2

from app import create_app


BODY = {
    "origin": {"latitude": 15.0, "longitude": 100.0},
    "destination": {"latitude": 15.001, "longitude": 100.002},
}


def response_with_route(seconds=123, nanos=0):
    return routing_v2.ComputeRoutesResponse(
        routes=[
            routing_v2.Route(
                distance_meters=150,
                duration={"seconds": seconds, "nanos": nanos},
                polyline={"encoded_polyline": "test-encoded-polyline"},
            )
        ]
    )


class WalkProxyTest(unittest.TestCase):
    endpoint = "/v1/routes/walk"
    travel_mode = routing_v2.RouteTravelMode.WALK

    def setUp(self):
        # Fail the test if implementation accidentally attempts ADC or a real RPC.
        for target in (
            "google.auth.default",
            "google.maps.routing_v2.RoutesClient.compute_routes",
            "socket.socket.connect",
        ):
            guard = patch(target, side_effect=AssertionError("Live access forbidden"))
            guard.start()
            self.addCleanup(guard.stop)
        self.routes = Mock()
        self.routes.compute_routes.return_value = response_with_route()
        self.factory = Mock(return_value=self.routes)
        self.verifier = Mock(return_value={"app_id": "mock-app"})
        self.app = create_app(self.factory, self.verifier)
        self.http = self.app.test_client()
        # Synthetic fixture only: never a live token or registered debug secret.
        self.http.environ_base["HTTP_X_FIREBASE_APPCHECK"] = "mock-app-check"

    def assert_error(self, result, status, category):
        self.assertEqual(result.status_code, status)
        self.assertEqual(result.get_json(), {"error": category})

    def test_health_does_not_initialize_adc_or_routes(self):
        result = self.app.test_client().get("/health")
        self.assertEqual(result.status_code, 200)
        self.assertEqual(result.get_json(), {"status": "ok"})
        self.factory.assert_not_called()
        self.verifier.assert_not_called()
        with patch("google.maps.routing_v2.RoutesClient") as constructor:
            default_app = create_app()
            self.assertEqual(default_app.test_client().get("/health").status_code, 200)
            constructor.assert_not_called()

    def test_missing_app_check_stops_before_validation_and_routes(self):
        result = self.app.test_client().post(self.endpoint, data="{")
        self.assert_error(result, 401, "APP_CHECK_REQUIRED")
        self.verifier.assert_not_called()
        self.factory.assert_not_called()
        self.routes.compute_routes.assert_not_called()

    def test_blank_app_check_is_required(self):
        result = self.http.post(self.endpoint, json=BODY,
                                headers={"X-Firebase-AppCheck": "   "})
        self.assert_error(result, 401, "APP_CHECK_REQUIRED")
        self.verifier.assert_not_called()
        self.factory.assert_not_called()

    def test_invalid_or_unverifiable_token_is_sanitized_and_blocks_routes(self):
        for exception in (ValueError, RuntimeError, DefaultCredentialsError):
            self.verifier.side_effect = exception("mock-app-check PRIVATE verifier details")
            with self.assertNoLogs(level="DEBUG"):
                result = self.http.post(self.endpoint, json=BODY)
            self.assert_error(result, 401, "APP_CHECK_INVALID")
            self.assertNotIn("mock-app-check", result.get_data(as_text=True))
            self.assertNotIn("PRIVATE", result.get_data(as_text=True))
        self.factory.assert_not_called()
        self.routes.compute_routes.assert_not_called()

    def test_valid_app_check_precedes_coordinate_validation(self):
        body = {**BODY, "origin": {"latitude": 91, "longitude": 100}}
        result = self.http.post(self.endpoint, json=body)
        self.assert_error(result, 400, "INVALID_ARGUMENT")
        self.verifier.assert_called_once_with("mock-app-check")
        self.factory.assert_not_called()

    def test_default_verifier_initializes_admin_once_with_no_credentials(self):
        firebase_app = Mock()
        registered = []

        def get_app():
            if not registered:
                raise ValueError("No default app")
            return registered[0]

        def initialize():
            registered.append(firebase_app)
            return firebase_app

        with patch("app.firebase_admin.get_app", side_effect=get_app), \
             patch("app.firebase_admin.initialize_app", side_effect=initialize) as init, \
             patch("app.app_check.verify_token", return_value={"private_claim": "not-for-client"}) as verify:
            http = create_app(self.factory).test_client()
            self.assertEqual(http.get("/health").status_code, 200)
            init.assert_not_called()
            for _ in range(2):
                result = http.post(self.endpoint, json=BODY,
                                   headers={"X-Firebase-AppCheck": "mock-app-check"})
                self.assertEqual(result.status_code, 200)
                self.assertEqual(set(result.get_json()), {"distanceMeters", "duration", "encodedPolyline"})
            init.assert_called_once_with()
            self.assertEqual(verify.call_count, 2)
            verify.assert_called_with("mock-app-check", app=firebase_app)

    def test_valid_request_mapping_server_mode_and_minimal_field_mask(self):
        result = self.http.post(self.endpoint, json=BODY)
        self.assertEqual(result.status_code, 200)
        self.verifier.assert_called_once_with("mock-app-check")
        self.routes.compute_routes.assert_called_once()
        args = self.routes.compute_routes.call_args.kwargs
        sent = args["request"]
        self.assertEqual(sent.origin.location.lat_lng.latitude, 15.0)
        self.assertEqual(sent.origin.location.lat_lng.longitude, 100.0)
        self.assertEqual(sent.destination.location.lat_lng.latitude, 15.001)
        self.assertEqual(sent.destination.location.lat_lng.longitude, 100.002)
        self.assertEqual(sent.travel_mode, self.travel_mode)
        self.assertFalse(sent.compute_alternative_routes)
        self.assertEqual(len(sent.intermediates), 0)
        self.assertEqual(sent.routing_preference, 0)
        self.assertEqual(
            args["metadata"],
            (("x-goog-fieldmask", "routes.distanceMeters,routes.duration,routes.polyline.encodedPolyline"),),
        )
        self.assertIsNone(args["retry"])
        self.assertEqual(args["timeout"], 15)

    def test_success_returns_only_three_fields_from_first_route(self):
        self.routes.compute_routes.return_value.routes.append(
            routing_v2.Route(distance_meters=999, polyline={"encoded_polyline": "second"})
        )
        result = self.http.post(self.endpoint, json=BODY)
        self.assertEqual(result.get_json(), {
            "distanceMeters": 150,
            "duration": "123s",
            "encodedPolyline": "test-encoded-polyline",
        })

    def test_duration_preserves_fractional_nanoseconds(self):
        self.routes.compute_routes.return_value = response_with_route(123, 123456789)
        result = self.http.post(self.endpoint, json=BODY)
        self.assertEqual(result.get_json()["duration"], "123.123456789s")

    def test_client_is_created_once_and_reused(self):
        for _ in range(2):
            self.assertEqual(self.http.post(self.endpoint, json=BODY).status_code, 200)
        self.factory.assert_called_once_with()

    def test_missing_malformed_non_json_and_oversized_body(self):
        cases = [
            {},
            {"data": "{}", "content_type": "text/plain"},
            {"data": "{", "content_type": "application/json"},
            {"data": "[" * 2000, "content_type": "application/json"},
            {"data": " " * (16 * 1024 + 1), "content_type": "application/json"},
            {"data": b"\xff", "content_type": "application/json"},
        ]
        for options in cases:
            with self.subTest(options=list(options)):
                self.assert_error(self.http.post(self.endpoint, **options), 400, "INVALID_ARGUMENT")
        self.factory.assert_not_called()

    def test_invalid_shape_extra_fields_and_client_mode_rejected(self):
        for body in (None, [], {}, {"origin": BODY["origin"]},
                     {**BODY, "travelMode": "WALK"}, {**BODY, "travelMode": "DRIVE"},
                     {**BODY, "mode": "drive"},
                     {**BODY, "intermediates": []}, {**BODY, "origin": None},
                     {**BODY, "origin": {**BODY["origin"], "altitude": 10}}):
            with self.subTest(body=body):
                self.assert_error(self.http.post(self.endpoint, data=json.dumps(body), content_type="application/json"), 400, "INVALID_ARGUMENT")
        self.factory.assert_not_called()

    def test_invalid_latitude_longitude_and_non_numeric_values(self):
        for waypoint in ("origin", "destination"):
            for field, limit in (("latitude", 90), ("longitude", 180)):
                for value in (-limit - 0.1, limit + 0.1, "15", None, True, False,
                              float("nan"), float("inf"), -float("inf"), 10**400):
                    with self.subTest(waypoint=waypoint, field=field, value_type=type(value).__name__):
                        body = copy.deepcopy(BODY)
                        body[waypoint][field] = value
                        self.assert_error(self.http.post(self.endpoint, data=json.dumps(body), content_type="application/json"), 400, "INVALID_ARGUMENT")
        self.factory.assert_not_called()

    def test_duplicate_keys_rejected(self):
        body = json.dumps(BODY).replace('"latitude": 15.0', '"latitude": 15.0, "latitude": 16.0')
        self.assert_error(self.http.post(self.endpoint, data=body, content_type="application/json"), 400, "INVALID_ARGUMENT")
        self.factory.assert_not_called()

    def test_coordinate_boundaries_accepted(self):
        body = {"origin": {"latitude": -90, "longitude": -180},
                "destination": {"latitude": 90, "longitude": 180}}
        self.assertEqual(self.http.post(self.endpoint, json=body).status_code, 200)

    def test_no_route(self):
        self.routes.compute_routes.return_value = routing_v2.ComputeRoutesResponse()
        self.assert_error(self.http.post(self.endpoint, json=BODY), 404, "NO_ROUTE")

    def test_invalid_upstream_route_does_not_disagree_with_flutter_model(self):
        for route in (
            routing_v2.Route(distance_meters=-1, polyline={"encoded_polyline": "x"}),
            routing_v2.Route(distance_meters=10),
            routing_v2.Route(duration={"seconds": -1}, polyline={"encoded_polyline": "x"}),
        ):
            self.routes.compute_routes.return_value = routing_v2.ComputeRoutesResponse(routes=[route])
            self.assert_error(self.http.post(self.endpoint, json=BODY), 502, "ROUTES_UPSTREAM_ERROR")

    def test_upstream_errors_are_sanitized_and_not_logged(self):
        sentinel = "PRIVATE upstream credential metadata and coordinates"
        cases = (
            (google_errors.InvalidArgument, 400, "INVALID_ARGUMENT"),
            (google_errors.ResourceExhausted, 429, "RESOURCE_EXHAUSTED"),
            (google_errors.TooManyRequests, 429, "RESOURCE_EXHAUSTED"),
            (google_errors.ServiceUnavailable, 503, "ROUTES_UNAVAILABLE"),
            (google_errors.DeadlineExceeded, 503, "ROUTES_UNAVAILABLE"),
            (google_errors.PermissionDenied, 502, "ROUTES_UPSTREAM_ERROR"),
            (RuntimeError, 502, "ROUTES_UPSTREAM_ERROR"),
        )
        with self.assertNoLogs(level="DEBUG"):
            for exception, status, category in cases:
                self.routes.compute_routes.side_effect = exception(sentinel)
                result = self.http.post(self.endpoint, json=BODY)
                self.assert_error(result, status, category)
                self.assertNotIn(sentinel, result.get_data(as_text=True))

    def test_adc_failure_is_sanitized_and_health_stays_available(self):
        self.factory.side_effect = DefaultCredentialsError("PRIVATE ADC details")
        self.assert_error(self.http.post(self.endpoint, json=BODY), 503, "ROUTES_UNAVAILABLE")
        self.assertEqual(self.http.get("/health").status_code, 200)

    def test_http_framework_errors_are_json_without_reflecting_input(self):
        self.assert_error(self.http.get("/unknown-private-value"), 404, "NOT_FOUND")
        self.assert_error(self.http.get(self.endpoint), 405, "METHOD_NOT_ALLOWED")


class DriveProxyTest(WalkProxyTest):
    # Run the entire auth/validation/error/quota contract for DRIVE as well.
    endpoint = "/v1/routes/drive"
    travel_mode = routing_v2.RouteTravelMode.DRIVE

    def test_walk_and_drive_share_client_and_preserve_response_contract(self):
        for endpoint, mode in (
            ("/v1/routes/walk", routing_v2.RouteTravelMode.WALK),
            ("/v1/routes/drive", routing_v2.RouteTravelMode.DRIVE),
        ):
            result = self.http.post(endpoint, json=BODY)
            self.assertEqual(result.status_code, 200)
            self.assertEqual(set(result.get_json()),
                             {"distanceMeters", "duration", "encodedPolyline"})
            self.assertEqual(self.routes.compute_routes.call_args.kwargs["request"].travel_mode, mode)
        self.factory.assert_called_once_with()
        self.assertEqual(self.verifier.call_count, 2)
        self.assertEqual(self.routes.compute_routes.call_count, 2)


if __name__ == "__main__":
    unittest.main()
