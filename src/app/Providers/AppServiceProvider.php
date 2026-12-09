<?php

namespace App\Providers;

use App\Support\Performance;
use Illuminate\Cache\RateLimiting\Limit;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\LazyLoadingViolationException;
use Illuminate\Support\Facades\Log;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\RateLimiter;
use Illuminate\Support\ServiceProvider;
use Prometheus\CollectorRegistry;
use Illuminate\Queue\Events\JobFailed;
use Illuminate\Queue\Events\JobProcessed;
use Illuminate\Queue\Events\JobProcessing;
use Illuminate\Support\Facades\Event;
use Prometheus\Storage\Redis as PrometheusRedis;


class AppServiceProvider extends ServiceProvider
{
    public function register(): void
    {

        $this->app->scoped(Performance::class);

        $this->app->singleton(CollectorRegistry::class, fn () => new CollectorRegistry(
            new PrometheusRedis([
                'host' => config('database.redis.default.host'),
                'port' => (int) config('database.redis.default.port'),
                'database' => (int) config('database.redis.default.database'),
            ])
        ));
    }

    public function boot(): void
    {
        $this->detectNPlusOne();

        RateLimiter::for('api', function (Request $request) {

            return Limit::perMinute(Performance::apiRateLimit())->by($request->user()?->id ?: $request->ip());
        });

        Event::listen(JobProcessing::class, fn (JobProcessing $e) => Log::info('job_started', [
            'job' => $e->job->resolveName(),
            'queue' => $e->job->getQueue(),
            'attempt' => $e->job->attempts(),
        ]));
        Event::listen(JobProcessed::class, fn (JobProcessed $e) => Log::info('job_finished', [
            'job' => $e->job->resolveName(),
        ]));
        Event::listen(JobFailed::class, fn (JobFailed $e) => Log::error('job_failed', [
            'job' => $e->job->resolveName(),
            'error' => $e->exception->getMessage(),
        ]));
    }


    private function detectNPlusOne(): void
    {
        Model::preventLazyLoading(! $this->app->isProduction());

        Model::handleLazyLoadingViolationUsing(function (Model $model, string $relation, LazyLoadingViolationException $e) {
            if (! Performance::on('eager_loading')) {
                return;
            }

            if ($this->app->runningUnitTests()) {
                throw $e;
            }

            Log::warning('N+1 query detected: '.$e->getMessage());
        });
    }
}
