import { HttpErrorResponse, provideHttpClient } from '@angular/common/http';
import {
  HttpTestingController,
  provideHttpClientTesting,
} from '@angular/common/http/testing';
import { TestBed } from '@angular/core/testing';
import { environment } from '../../environments/environment';
import { VerifyTokenService } from './verify-token.service';

describe('VerifyTokenService', () => {
  let service: VerifyTokenService;
  let httpMock: HttpTestingController;

  const API_URL = `${environment.apiUrl}/api/authentication/verify-token`;

  beforeEach(() => {
    TestBed.configureTestingModule({
      providers: [provideHttpClient(), provideHttpClientTesting()],
    });
    service = TestBed.inject(VerifyTokenService);
    httpMock = TestBed.inject(HttpTestingController);
  });

  afterEach(() => {
    httpMock.verify();
  });

  it('calls GET verify-token', () => {
    service.verifyTokenViaAPI().subscribe();

    const req = httpMock.expectOne(API_URL);
    expect(req.request.method).toBe('GET');

    req.flush({ status: 200, responseMessage: 'ok' });
  });

  it('isTokenValid emits true when the API call succeeds', () => {
    let result: boolean | undefined;
    service.isTokenValid().subscribe((value) => (result = value));

    httpMock.expectOne(API_URL).flush({ status: 200, responseMessage: 'ok' });

    expect(result).toBe(true);
  });

  it('isTokenValid emits false (not an error) when the API call fails with 401', () => {
    let result: boolean | undefined;
    let errored = false;
    service.isTokenValid().subscribe({
      next: (value) => (result = value),
      error: () => (errored = true),
    });

    httpMock
      .expectOne(API_URL)
      .flush(null, { status: 401, statusText: 'Unauthorized' });

    expect(result).toBe(false);
    expect(errored).toBe(false);
  });

  it.each([
    [0, 'Unknown Error'],
    [429, 'Too Many Requests'],
    [500, 'Internal Server Error'],
    [503, 'Service Unavailable'],
  ])(
    'isTokenValid errors, without calling the token invalid, on status %i',
    (status, statusText) => {
      const next = vi.fn();
      let failure: HttpErrorResponse | undefined;
      service.isTokenValid().subscribe({
        next,
        error: (error: HttpErrorResponse) => (failure = error),
      });

      httpMock
        .expectOne(API_URL)
        .error(new ProgressEvent('error'), { status, statusText });

      expect(next).not.toHaveBeenCalled();
      expect(failure?.status).toBe(status);
    },
  );
});
