// k6 load test of the Event Service: public event list + registration of the test member.
// Run through scripts/demo/05-load-test.sh.
import http from 'k6/http'
import { check, sleep } from 'k6'

const BASE_URL = __ENV.BASE_URL || 'http://host.docker.internal:8080'
const VUS = Number(__ENV.VUS || 30)
const DURATION = __ENV.DURATION || '60s'

export const options = {
  scenarios: {
    // Anonymous visitors browsing the event list.
    browse: { executor: 'constant-vus', vus: VUS, duration: DURATION, exec: 'browse' },
    // One member registering and unregistering (one user may hold one registration per event).
    register: { executor: 'constant-vus', vus: 1, duration: DURATION, exec: 'register' },
  },
  thresholds: {
    'http_req_failed{scenario:browse}': ['rate<0.01'],
    'http_req_duration{scenario:browse}': ['p(95)<500'],
  },
  summaryTrendStats: ['avg', 'med', 'p(95)', 'p(99)', 'max'],
}

export function setup() {
  const res = http.post(`${BASE_URL}/auth/realms/taborapp/protocol/openid-connect/token`, {
    grant_type: 'password',
    client_id: 'taborapp-frontend',
    username: 'clan@taborapp.test',
    password: __ENV.TEST_USER_PASSWORD || 'taborapp123',
    scope: 'openid',
  })
  check(res, { 'token obtained': (r) => r.status === 200 })
  const events = http.get(`${BASE_URL}/api/events?limit=1`).json()
  return { token: res.json('access_token'), eventId: events.items[0].id }
}

export function browse() {
  const res = http.get(`${BASE_URL}/api/events?limit=20`, { tags: { name: 'GET /api/events' } })
  check(res, { 'events 200': (r) => r.status === 200 })
  sleep(0.1)
}

export function register(data) {
  const params = { headers: { Authorization: `Bearer ${data.token}` } }
  const url = `${BASE_URL}/api/events/${data.eventId}/registrations`
  const created = http.post(url, null, { ...params, tags: { name: 'POST registrations' } })
  check(created, { 'registration 201/409': (r) => r.status === 201 || r.status === 409 })
  http.del(`${url}/me`, null, { ...params, tags: { name: 'DELETE registration' } })
  sleep(0.5)
}
