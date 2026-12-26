import { RenderMode, ServerRoute } from '@angular/ssr';

// The session lives in sessionStorage, which the server can't read. A guarded page rendered there always redirects to /login, which ends the session.
export const serverRoutes: ServerRoute[] = [
  { path: 'login', renderMode: RenderMode.Prerender },
  { path: '**', renderMode: RenderMode.Client },
];
