import { RenderMode } from '@angular/ssr';
import { routes } from './app.routes';
import { serverRoutes } from './app.routes.server';
import { authGuard } from './services/auth.guard';

describe('serverRoutes', () => {
  const renderModeOf = (path: string) =>
    (
      serverRoutes.find((route) => route.path === path) ??
      serverRoutes.find((route) => route.path === '**')
    )?.renderMode;

  const guardedPaths = routes
    .filter((route) => route.canActivate?.includes(authGuard))
    .map((route) => route.path!);

  it('finds the guarded routes', () => {
    expect(guardedPaths.length).toBeGreaterThan(0);
  });

  it.each(guardedPaths)(
    'renders /%s only in the browser, where the session is',
    (path) => {
      expect(renderModeOf(path)).toBe(RenderMode.Client);
    },
  );

  it('prerenders the login page', () => {
    expect(renderModeOf('login')).toBe(RenderMode.Prerender);
  });
});
